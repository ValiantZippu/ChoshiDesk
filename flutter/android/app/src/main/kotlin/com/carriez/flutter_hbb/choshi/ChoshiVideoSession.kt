package com.carriez.flutter_hbb.choshi

import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.view.TextureRegistry
import java.nio.ByteBuffer
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

/**
 * One display's decoder + GL renderer pair. The Rust video thread only ever
 * touches [offer], which copies the access unit and hands it to a bounded
 * queue, so a slow decoder can never block the network or the UI thread.
 */
internal class ChoshiVideoSession(
    private val display: Int,
    textures: TextureRegistry,
    private val widthHint: Int,
    private val heightHint: Int,
    private val params: () -> ChoshiShaderParams,
    private val emit: (String, Map<String, Any>) -> Unit,
    private val onReady: (Int, Boolean) -> Unit,
    private val onTerminalError: (Int, String) -> Unit,
) {
    private val producer = textures.createSurfaceProducer()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val queue = LinkedBlockingQueue<PendingFrame>(QUEUE_CAPACITY)
    private val worker = Thread({ runWorker() }, "choshi-video-$display")

    @Volatile
    private var running = true

    @Volatile
    private var awaitingKey = true

    private var firstFrameNotified = false
    private var pendingSurface: PendingSurface? = null
    private var lastReportedSize = ""

    init {
        producer.setSize(widthHint.coerceAtLeast(1), heightHint.coerceAtLeast(1))
    }

    fun start() {
        worker.start()
    }

    fun offer(mime: String, data: ByteBuffer, ptsUs: Long, key: Boolean): Boolean {
        if (!running) return false
        if (awaitingKey) {
            if (!key) return true
            awaitingKey = false
        }
        val bytes = ByteArray(data.remaining())
        data.get(bytes)
        val frame = PendingFrame(mime, bytes, ptsUs, key)
        if (!queue.offer(frame)) {
            if (key) {
                queue.clear()
                queue.offer(frame)
            }
        }
        return true
    }

    fun stop() {
        running = false
        queue.clear()
        val thread = worker
        if (thread !== Thread.currentThread()) {
            thread.interrupt()
            try {
                thread.join(2_000)
            } catch (e: InterruptedException) {
                Thread.currentThread().interrupt()
            }
        }
    }

    private fun runWorker() {
        var localDecoder: ChoshiVideoDecoder? = null
        var localRenderer: ChoshiGlRenderer? = null
        try {
            val gl = ChoshiGlRenderer(
                tag = display.toString(),
                producer = producer,
                params = params,
                widthHint = widthHint,
                heightHint = heightHint,
                onSize = { width, height ->
                    val key = "$width:$height"
                    if (key != lastReportedSize) {
                        lastReportedSize = key
                        pendingSurface = PendingSurface(width, height)
                        if (firstFrameNotified) {
                            emitPendingSurface()
                        }
                    }
                },
                onFirstFrame = {
                    if (!firstFrameNotified) {
                        firstFrameNotified = true
                        emitPendingSurface()
                        onReady(display, true)
                    }
                },
                onError = { message -> fail(message) },
            )
            localRenderer = gl
            val surface = gl.start()

            var decMime: String? = null
            while (running) {
                val frame = try {
                    queue.poll(POLL_MS, TimeUnit.MILLISECONDS)
                } catch (e: InterruptedException) {
                    break
                } ?: continue
                if (!running) break
                if (localDecoder == null || decMime != frame.mime) {
                    localDecoder?.release()
                    val dec = ChoshiVideoDecoder(
                        mime = frame.mime,
                        widthHint = widthHint,
                        heightHint = heightHint,
                        outputSurface = surface,
                        onFormat = { width, height, _, _, _, _ ->
                            gl.updateSize(width, height)
                        },
                        onFirstFrame = {
                            // The decoder's output is not yet visible. Readiness
                            // is signalled from the GL swap above.
                        },
                        onError = { message -> fail(message) },
                    )
                    localDecoder = dec
                    decMime = frame.mime
                }
                localDecoder.push(frame.data, frame.ptsUs, frame.key)
            }
        } catch (t: Throwable) {
            fail(t.message ?: t.javaClass.simpleName)
        } finally {
            running = false
            try {
                localDecoder?.release()
            } catch (t: Throwable) {
                Log.w(TAG, "decoder cleanup failed", t)
            }
            try {
                localRenderer?.stop()
            } catch (t: Throwable) {
                Log.w(TAG, "renderer cleanup failed", t)
            }
            mainHandler.post {
                try {
                    producer.release()
                } catch (t: Throwable) {
                    Log.w(TAG, "producer cleanup failed", t)
                }
            }
            onReady(display, false)
        }
    }

    private fun emitPendingSurface() {
        val surface = pendingSurface ?: return
        if (lastReportedSize.isEmpty()) return
        emit(
            "onTextureReady",
            mapOf(
                "display" to display,
                "textureId" to producer.id(),
                "width" to surface.width,
                "height" to surface.height,
            ),
        )
    }

    private fun fail(message: String) {
        if (!running) return
        running = false
        queue.clear()
        Log.e(TAG, "display $display: $message")
        emit(
            "onPipelineError",
            mapOf(
                "display" to display,
                "message" to message,
            ),
        )
        onTerminalError(display, message)
    }

    private data class PendingFrame(
        val mime: String,
        val data: ByteArray,
        val ptsUs: Long,
        val key: Boolean,
    )

    private data class PendingSurface(
        val width: Int,
        val height: Int,
    )

    private companion object {
        const val TAG = "ChoshiSession"
        const val QUEUE_CAPACITY = 6
        const val POLL_MS = 50L
    }
}
