package com.parsgrand.voiceaccept

import kotlin.math.max
import kotlin.math.min

/**
 * v1.6.0 microphone sensitivity model — a Kotlin mirror of
 * `lib/audio/mic_sensitivity.dart` so the IME / bubble / tile recording path
 * behaves exactly like the Flutter studio.
 *
 *  - 0.2 «کم»: 0 dB gain, VAD threshold ×1.2
 *  - 1.0 «استاندارد»: ≤ 6 dB gentle pre-ASR gain, classic VAD threshold,
 *    raw VAD frames (room hum never starts a recording)
 *  - 2.0 «بسیار حساس»: ≤ 15 dB gain, VAD threshold ×0.5, frame normalization
 */
object MicSensitivityKo {
    const val MIN = 0.2f
    const val MAX = 2.0f
    const val STANDARD = 1.0f

    fun clamp(value: Float): Float {
        if (value.isNaN() || value.isInfinite()) return STANDARD
        return value.coerceIn(MIN, MAX)
    }

    fun maxGainDb(sensitivity: Float): Double {
        val s = clamp(sensitivity)
        if (s <= STANDARD) {
            val t = ((s - MIN) / (STANDARD - MIN)).coerceIn(0f, 1f)
            return 6.0 * t
        }
        val t = ((s - STANDARD) / (MAX - STANDARD)).coerceIn(0f, 1f)
        return 6.0 + 9.0 * t
    }

    fun vadThresholdScale(sensitivity: Float): Float {
        val s = clamp(sensitivity)
        if (s <= STANDARD) {
            val t = ((STANDARD - s) / (STANDARD - MIN)).coerceIn(0f, 1f)
            return 1.0f + 0.2f * t
        }
        val t = ((s - STANDARD) / (MAX - STANDARD)).coerceIn(0f, 1f)
        return 1.0f - 0.5f * t
    }

    fun noiseFloorFactor(sensitivity: Float): Float {
        val s = clamp(sensitivity)
        if (s <= STANDARD) {
            val t = ((STANDARD - s) / (STANDARD - MIN)).coerceIn(0f, 1f)
            return 3.0f + 0.6f * t
        }
        val t = ((s - STANDARD) / (MAX - STANDARD)).coerceIn(0f, 1f)
        return 3.0f - 0.5f * t
    }

    fun normalizesVadFrames(sensitivity: Float): Boolean = clamp(sensitivity) > STANDARD + 0.05f

    /** Effective VAD threshold mirroring the Dart EnergyVad rule. */
    fun effectiveThreshold(threshold: Float, noiseFloor: Float, sensitivity: Float): Float {
        val base = threshold * vadThresholdScale(sensitivity)
        val floor = noiseFloor * noiseFloorFactor(sensitivity)
        return max(base, floor)
    }

    fun normalizeLevel(rms: Float, sensitivity: Float): Float {
        val g = QuietVoiceGain.gainFor(rms, maxGainDb = maxGainDb(sensitivity))
        return min(rms * g, 0.95f)
    }
}
