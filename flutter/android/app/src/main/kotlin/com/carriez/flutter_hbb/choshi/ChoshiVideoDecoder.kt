package com.carriez.flutter_hbb.choshi

import android.media.MediaCodec
import android.media.MediaCodecList
import android.media.MediaFormat
import android.os.Build
import android.util.Log
import android.view.Surface
import java.nio.ByteBuffer

/**
 * Low-latency MediaCodec decoder that renders directly into the GL renderer's
 * SurfaceTexture. No YUV buffers and no CPU colour conversion are involved.
 */
internal class ChoshiVideoDecoder(
    private val mime: String,
    private val widthHint: Int,
    private val heightHint: Int,
    private val outputSurface: Surface,
    private val onFormat: (width: Int, height: Int, bufferWidth: Int, bufferHeight: Int, cropLeft: Int, cropTop: Int) -> Unit,
    private val onFirstFrame: () -> Unit,
    private val onError: (String) -> Unit,
) {
    private var codec: MediaCodec? = null
    private var failed = false
    private var firstFrameDelivered = false
    private var lastFormatKey: String? = null
    private val bufferInfo = MediaCodec.BufferInfo()
    private var nextPtsUs = 0L

    fun push(data: ByteArray, ptsUs: Long, key: Boolean) {
        if (failed) return
        val decoder = codec ?: configure(data) ?: return
        if (failed) return

        var inputIndex = decoder.dequeueInputBuffer(2_000)
        if (inputIndex < 0) {
            drain(decoder)
            inputIndex = decoder.dequeueInputBuffer(4_000)
        }
        if (inputIndex < 0) {
            // Dropping one access unit is cheaper than stalling the network
            // thread; the stream recovers on the next keyframe.
            return
        }

        val input = decoder.getInputBuffer(inputIndex)
        if (input == null) {
            fail("input buffer unavailable")
            return
        }
        input.clear()
        if (data.size > input.capacity()) {
            fail("access unit too large: ${data.size} > ${input.capacity()}")
            return
        }
        input.put(data)

        val pts = if (ptsUs > nextPtsUs) ptsUs else nextPtsUs + 16_667L
        nextPtsUs = pts
        val flags = if (key) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0
        try {
            decoder.queueInputBuffer(inputIndex, 0, data.size, pts, flags)
        } catch (e: RuntimeException) {
            fail("queueInputBuffer: ${e.message}")
            return
        }
        drain(decoder)
    }

    fun release() {
        val decoder = codec
        codec = null
        if (decoder != null) {
            try {
                decoder.stop()
            } catch (e: RuntimeException) {
                Log.w(TAG, "decoder stop: ${e.message}")
            }
            try {
                decoder.release()
            } catch (e: RuntimeException) {
                Log.w(TAG, "decoder release: ${e.message}")
            }
        }
    }

    private fun configure(firstFrame: ByteArray): MediaCodec? {
        val config = extractCodecConfig(firstFrame)
        val width = widthHint.takeIf { it > 0 } ?: FALLBACK_WIDTH
        val height = heightHint.takeIf { it > 0 } ?: FALLBACK_HEIGHT
        val lowLatency = Build.VERSION.SDK_INT >= 30

        createAndStart(buildFormat(width, height, config, lowLatency))?.let {
            codec = it
            return it
        }
        if (lowLatency) {
            createAndStart(buildFormat(width, height, config, false))?.let {
                codec = it
                return it
            }
        }
        createAndStart(buildFormat(width, height, config, false, false))?.let {
            codec = it
            return it
        }
        fail("no decoder for $mime ${width}x$height")
        return null
    }

    private fun buildFormat(
        width: Int,
        height: Int,
        config: CodecConfig,
        lowLatency: Boolean,
        tuned: Boolean = true,
    ): MediaFormat {
        val format = MediaFormat.createVideoFormat(mime, width, height)
        format.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 4 * 1024 * 1024)
        if (tuned && Build.VERSION.SDK_INT >= 23) {
            format.setInteger(MediaFormat.KEY_PRIORITY, 0)
        }
        if (tuned && lowLatency) {
            format.setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
        }
        if (tuned && Build.VERSION.SDK_INT >= 33) {
            format.setInteger(MediaFormat.KEY_ALLOW_FRAME_DROP, 1)
        }

        if (config.vps != null) {
            format.setByteBuffer("csd-0", ByteBuffer.wrap(config.vps))
            config.sps?.let { format.setByteBuffer("csd-1", ByteBuffer.wrap(it)) }
            config.pps?.let { format.setByteBuffer("csd-2", ByteBuffer.wrap(it)) }
        } else {
            config.sps?.let { format.setByteBuffer("csd-0", ByteBuffer.wrap(it)) }
            config.pps?.let { format.setByteBuffer("csd-1", ByteBuffer.wrap(it)) }
        }
        return format
    }

    private fun createAndStart(format: MediaFormat): MediaCodec? {
        var candidate: MediaCodec? = null
        return try {
            val name = MediaCodecList(MediaCodecList.REGULAR_CODECS)
                .findDecoderForFormat(format)
            candidate = if (name != null) {
                MediaCodec.createByCodecName(name)
            } else {
                MediaCodec.createDecoderByType(mime)
            }
            candidate.configure(format, outputSurface, null, 0)
            candidate.start()
            candidate
        } catch (e: Exception) {
            Log.w(TAG, "decoder candidate failed: ${e.message}")
            try {
                candidate?.release()
            } catch (_: Exception) {
            }
            null
        }
    }

    private fun drain(decoder: MediaCodec) {
        while (!failed) {
            val outputIndex = try {
                decoder.dequeueOutputBuffer(bufferInfo, 0)
            } catch (e: RuntimeException) {
                fail("dequeueOutputBuffer: ${e.message}")
                return
            }
            when {
                outputIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                    try {
                        reportFormat(decoder.outputFormat)
                    } catch (e: RuntimeException) {
                        Log.w(TAG, "read output format: ${e.message}")
                    }
                }

                outputIndex >= 0 -> {
                    val isConfig =
                        bufferInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0
                    val isEnd =
                        bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                    val render = !isConfig && !isEnd
                    try {
                        decoder.releaseOutputBuffer(outputIndex, render)
                    } catch (e: RuntimeException) {
                        fail("releaseOutputBuffer: ${e.message}")
                        return
                    }
                    if (render) {
                        if (!firstFrameDelivered) {
                            firstFrameDelivered = true
                            onFirstFrame()
                        }
                        if (lastFormatKey == null) {
                            try {
                                reportFormat(decoder.outputFormat)
                            } catch (_: RuntimeException) {
                            }
                        }
                    }
                }

                outputIndex == MediaCodec.INFO_TRY_AGAIN_LATER -> return
                outputIndex == MediaCodec.INFO_OUTPUT_BUFFERS_CHANGED -> Unit
                else -> return
            }
        }
    }

    private fun reportFormat(format: MediaFormat) {
        val bufferWidth = intOr(format, MediaFormat.KEY_WIDTH, widthHint.coerceAtLeast(1))
        val bufferHeight = intOr(format, MediaFormat.KEY_HEIGHT, heightHint.coerceAtLeast(1))
        val cropLeft = intOr(format, "crop-left", 0)
        val cropTop = intOr(format, "crop-top", 0)
        val cropRight = intOr(format, "crop-right", bufferWidth - 1)
        val cropBottom = intOr(format, "crop-bottom", bufferHeight - 1)
        val width = (cropRight - cropLeft + 1).coerceAtLeast(1)
        val height = (cropBottom - cropTop + 1).coerceAtLeast(1)
        val key = "$width:$height:$bufferWidth:$bufferHeight:$cropLeft:$cropTop"
        if (key == lastFormatKey) return
        lastFormatKey = key
        onFormat(width, height, bufferWidth, bufferHeight, cropLeft, cropTop)
    }

    private fun intOr(format: MediaFormat, key: String, fallback: Int): Int {
        return try {
            if (format.containsKey(key)) format.getInteger(key) else fallback
        } catch (e: RuntimeException) {
            fallback
        }
    }

    private fun fail(message: String) {
        if (failed) return
        failed = true
        Log.e(TAG, message)
        val decoder = codec
        codec = null
        if (decoder != null) {
            try {
                decoder.stop()
            } catch (_: RuntimeException) {
            }
            try {
                decoder.release()
            } catch (_: RuntimeException) {
            }
        }
        onError(message)
    }

    private fun extractCodecConfig(data: ByteArray): CodecConfig {
        var vps: ByteArray? = null
        var sps: ByteArray? = null
        var pps: ByteArray? = null
        var cursor = 0
        while (cursor + 3 < data.size) {
            val start = findStartCode(data, cursor) ?: break
            val headerIndex = start.index + start.length
            if (headerIndex >= data.size) break
            val nextIndex = findStartCode(data, headerIndex)?.index ?: data.size
            var end = nextIndex
            while (end > headerIndex && data[end - 1].toInt() == 0) {
                end--
            }
            if (end > start.index + start.length) {
                val header = data[headerIndex].toInt() and 0xFF
                val nalType = if (mime == MIME_H264) {
                    header and 0x1F
                } else {
                    (header shr 1) and 0x3F
                }
                when {
                    mime == MIME_H264 && nalType == 7 -> sps = data.copyOfRange(start.index, end)
                    mime == MIME_H264 && nalType == 8 -> pps = data.copyOfRange(start.index, end)
                    mime == MIME_HEVC && nalType == 32 -> vps = data.copyOfRange(start.index, end)
                    mime == MIME_HEVC && nalType == 33 -> sps = data.copyOfRange(start.index, end)
                    mime == MIME_HEVC && nalType == 34 -> pps = data.copyOfRange(start.index, end)
                }
            }
            cursor = nextIndex
        }
        return CodecConfig(vps, sps, pps)
    }

    private fun findStartCode(data: ByteArray, from: Int): StartCode? {
        var i = from
        while (i + 2 < data.size) {
            if (data[i].toInt() == 0 && data[i + 1].toInt() == 0) {
                if (data[i + 2].toInt() == 1) {
                    return StartCode(i, 3)
                }
                if (i + 3 < data.size &&
                    data[i + 2].toInt() == 0 &&
                    data[i + 3].toInt() == 1
                ) {
                    return StartCode(i, 4)
                }
            }
            i++
        }
        return null
    }

    private data class StartCode(val index: Int, val length: Int)

    private data class CodecConfig(
        val vps: ByteArray?,
        val sps: ByteArray?,
        val pps: ByteArray?,
    )

    private companion object {
        const val TAG = "ChoshiDecoder"
        const val MIME_H264 = "video/avc"
        const val MIME_HEVC = "video/hevc"
        const val FALLBACK_WIDTH = 1920
        const val FALLBACK_HEIGHT = 1080
    }
}
