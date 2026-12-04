package com.carriez.flutter_hbb.choshi

import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Registers the Choshi video texture channel. Kept separate from MainActivity
 * so the whole pipeline can be disabled by not adding this plugin.
 */
class ChoshiVideoPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private val mainHandler = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var pipeline: ChoshiVideoPipeline? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val methodChannel = MethodChannel(binding.binaryMessenger, CHANNEL)
        val videoPipeline = ChoshiVideoPipeline(
            context = binding.applicationContext,
            textures = binding.textureRegistry,
            emit = { method, arguments ->
                mainHandler.post {
                    channel?.invokeMethod(method, arguments)
                }
            },
        )
        methodChannel.setMethodCallHandler(this)
        channel = methodChannel
        pipeline = videoPipeline
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        pipeline?.stop()
        pipeline = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val videoPipeline = pipeline
        if (videoPipeline == null) {
            result.notImplemented()
            return
        }
        try {
            when (call.method) {
                "start" -> {
                    val display = call.argument<Int>("display") ?: 0
                    val width = call.argument<Int>("width") ?: 0
                    val height = call.argument<Int>("height") ?: 0
                    result.success(videoPipeline.start(display, width, height))
                }

                "stop" -> {
                    videoPipeline.stop()
                    result.success(null)
                }

                "setParams" -> {
                    videoPipeline.setParams(call.arguments)
                    result.success(null)
                }

                else -> result.notImplemented()
            }
        } catch (t: Throwable) {
            Log.e(TAG, "method ${call.method} failed", t)
            result.error("choshi_video", t.message ?: t.javaClass.simpleName, null)
        }
    }

    private companion object {
        const val TAG = "ChoshiPlugin"
        const val CHANNEL = "choshi/video"
    }
}
