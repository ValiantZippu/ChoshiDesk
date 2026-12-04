package com.carriez.flutter_hbb.choshi

import android.content.Context
import android.util.Log
import androidx.annotation.Keep
import ffi.FFI
import io.flutter.view.TextureRegistry
import java.nio.ByteBuffer

/**
 * Flutter-side owner of all native video sessions.
 *
 * Activation is a two-phase handshake with Rust: [start] installs the JNI sink
 * so encoded frames begin to arrive while the software decoder is still
 * producing fallback images. Each display flips to native presentation only
 * after its GL renderer has actually presented a frame.
 *
 * [start] runs on the platform thread and is therefore the only place that
 * touches [TextureRegistry]. Frames arrive on Rust's video thread and only ever
 * reach [ChoshiVideoSession.offer].
 */
internal class ChoshiVideoPipeline(
    @Suppress("UNUSED_PARAMETER") context: Context,
    private val textures: TextureRegistry,
    private val emit: (String, Map<String, Any>) -> Unit,
) {
    private val sessions = LinkedHashMap<Int, ChoshiVideoSession>()

    @Volatile
    private var active = false

    @Volatile
    private var params = ChoshiShaderParams()

    fun start(display: Int, width: Int, height: Int): Boolean {
        synchronized(sessions) {
            if (!sessions.containsKey(display)) {
                FFI.setChoshiVideoReady(display, false)
                lateinit var created: ChoshiVideoSession
                created = ChoshiVideoSession(
                    display = display,
                    textures = textures,
                    widthHint = width,
                    heightHint = height,
                    params = { params },
                    emit = { method, arguments ->
                        val current = synchronized(sessions) { sessions[display] === created }
                        if (current) {
                            emit(method, arguments)
                        }
                    },
                    onReady = { target, ready ->
                        val current = synchronized(sessions) { sessions[target] === created }
                        if (current) {
                            FFI.setChoshiVideoReady(target, ready)
                        }
                    },
                    onTerminalError = { target, _ ->
                        synchronized(sessions) {
                            if (sessions[target] === created) {
                                sessions.remove(target)
                            }
                        }
                    },
                )
                sessions[display] = created
                created.start()
            }
        }
        active = true
        FFI.setChoshiVideoSink(this, true)
        return true
    }

    fun setParams(arguments: Any?) {
        val map = arguments as? Map<*, *> ?: return
        params = ChoshiShaderParams.fromMap(map)
    }

    fun stop() {
        active = false
        FFI.setChoshiVideoSink(null, false)
        val pending = synchronized(sessions) {
            val copy = sessions.values.toList()
            sessions.clear()
            copy
        }
        pending.forEach {
            try {
                it.stop()
            } catch (t: Throwable) {
                Log.w(TAG, "session stop failed", t)
            }
        }
    }

    /**
     * Called from Rust through JNI. Never blocks: the access unit is copied and
     * queued to this display's worker thread. A missing session means Dart has
     * not started this display yet (or it failed); returning false keeps the
     * software decoder on the existing path.
     */
    @Keep
    fun pushFrame(display: Int, mime: String, data: ByteBuffer, ptsUs: Long, key: Boolean): Boolean {
        if (!active) return false
        if (mime != MIME_H264 && mime != MIME_HEVC) return false
        if (!data.hasRemaining()) return true

        val session = synchronized(sessions) { sessions[display] } ?: return false
        return session.offer(mime, data, ptsUs, key)
    }

    private companion object {
        const val TAG = "ChoshiPipeline"
        const val MIME_H264 = "video/avc"
        const val MIME_HEVC = "video/hevc"
    }
}
