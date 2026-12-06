package com.carriez.flutter_hbb.choshi

import android.app.Activity
import android.content.Context
import android.graphics.Point
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.hardware.display.DisplayManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.Display
import androidx.annotation.RequiresApi
import ffi.FFI
import org.json.JSONObject
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Reports the tablet's natural panel size, rotation and fold state to Rust.
 *
 * The express lane keeps the last report, so a desktop that connects later
 * still receives the panel before the first telemetry ACK. Rotation and fold
 * changes are pushed while the link is live.
 */
object ChoshiPanelReporter {
    private var activity: Activity? = null
    private var displayManager: DisplayManager? = null
    private var sensorManager: SensorManager? = null
    private var sender: ExecutorService? = null
    private var foldable = false
    private var foldState: String? = null

    @Volatile
    private var lastPayload: String? = null

    private val mainHandler = Handler(Looper.getMainLooper())

    @JvmStatic
    fun start(activity: Activity) {
        stop()
        this.activity = activity
        lastPayload = null
        sender = Executors.newSingleThreadExecutor { runnable ->
            Thread(runnable, "choshi-panel-report").apply { isDaemon = true }
        }
        val displays = activity.getSystemService(Context.DISPLAY_SERVICE) as? DisplayManager
        displays?.registerDisplayListener(displayListener, mainHandler)
        displayManager = displays
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            registerHinge(activity)
        }
        report()
    }

    @JvmStatic
    fun stop() {
        displayManager?.unregisterDisplayListener(displayListener)
        sensorManager?.unregisterListener(hingeListener)
        displayManager = null
        sensorManager = null
        activity = null
        foldable = false
        foldState = null
        lastPayload = null
        sender?.shutdownNow()
        sender = null
    }

    /** Re-reads the window after a configuration change or fold. */
    @JvmStatic
    fun report() {
        val activity = activity ?: return
        val payload = metricsJson(activity) ?: return
        if (payload == lastPayload) return
        lastPayload = payload
        sender?.execute {
            FFI.choshiPanelMetrics(payload)
        }
    }

    @RequiresApi(Build.VERSION_CODES.R)
    private fun registerHinge(activity: Activity) {
        val sensors = activity.getSystemService(Context.SENSOR_SERVICE) as? SensorManager ?: return
        val hinge = sensors.getDefaultSensor(Sensor.TYPE_HINGE_ANGLE) ?: return
        foldable = true
        foldState = "unknown"
        sensors.registerListener(hingeListener, hinge, SensorManager.SENSOR_DELAY_NORMAL, mainHandler)
        sensorManager = sensors
    }

    @Suppress("DEPRECATION")
    private fun metricsJson(activity: Activity): String? {
        val display = activity.windowManager.defaultDisplay ?: return null
        val rotation = display.rotation * 90
        var width = 0
        var height = 0
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            val mode = display.mode
            width = mode.physicalWidth
            height = mode.physicalHeight
        }
        if (width <= 0 || height <= 0) {
            val size = Point()
            display.getRealSize(size)
            width = size.x
            height = size.y
            if (rotation == 90 || rotation == 270) {
                val swap = width
                width = height
                height = swap
            }
        }
        if (width <= 0 || height <= 0) return null

        val payload = JSONObject()
            .put("width_px", width)
            .put("height_px", height)
            .put("density_dpi", activity.resources.displayMetrics.densityDpi)
            .put("rotation", rotation)
            .put("is_foldable", foldable)
        if (foldable) {
            payload.put("fold_state", foldState ?: "unknown")
        }
        return payload.toString()
    }

    private val displayListener = object : DisplayManager.DisplayListener {
        override fun onDisplayAdded(displayId: Int) = Unit

        override fun onDisplayRemoved(displayId: Int) = Unit

        override fun onDisplayChanged(displayId: Int) {
            if (displayId == Display.DEFAULT_DISPLAY) {
                report()
            }
        }
    }

    private val hingeListener = object : SensorEventListener {
        override fun onSensorChanged(event: SensorEvent) {
            if (event.sensor.type != Sensor.TYPE_HINGE_ANGLE) return
            val angle = event.values.firstOrNull() ?: return
            val next = when {
                angle <= 10f -> "folded"
                angle >= 170f -> "unfolded"
                else -> "half_opened"
            }
            if (next != foldState) {
                foldState = next
                report()
            }
        }

        override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit
    }
}
