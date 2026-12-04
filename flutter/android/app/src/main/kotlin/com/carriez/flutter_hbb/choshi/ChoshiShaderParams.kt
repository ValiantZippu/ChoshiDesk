package com.carriez.flutter_hbb.choshi

import androidx.annotation.Keep

/**
 * Display-space parameters for the Choshi video shader.
 *
 * Ranges are enforced here as a second line of defence; the Dart controller
 * clamps before sending so the UI never jumps when a value is out of range.
 */
@Keep
data class ChoshiShaderParams(
    val sharpness: Float = 0.55f,
    val contrast: Float = 1.0f,
    val blackLevel: Float = 0.02f,
    val gamma: Float = 1.0f,
    val saturation: Float = 1.0f,
) {
    fun sanitized(): ChoshiShaderParams = ChoshiShaderParams(
        sharpness = sharpness.coerceIn(0.0f, 1.0f),
        contrast = contrast.coerceIn(0.5f, 1.5f),
        blackLevel = blackLevel.coerceIn(0.0f, 0.15f),
        gamma = gamma.coerceIn(0.7f, 1.4f),
        saturation = saturation.coerceIn(0.0f, 1.5f),
    )

    companion object {
        fun fromMap(map: Map<*, *>?): ChoshiShaderParams {
            if (map == null) return ChoshiShaderParams()
            fun value(key: String, fallback: Float): Float =
                (map[key] as? Number)?.toFloat() ?: fallback
            return ChoshiShaderParams(
                sharpness = value("sharpness", 0.55f),
                contrast = value("contrast", 1.0f),
                blackLevel = value("blackLevel", 0.02f),
                gamma = value("gamma", 1.0f),
                saturation = value("saturation", 1.0f),
            ).sanitized()
        }
    }
}
