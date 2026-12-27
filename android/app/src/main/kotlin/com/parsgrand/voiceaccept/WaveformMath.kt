package com.parsgrand.voiceaccept

import kotlin.math.log10

/**
 * v1.8.0 — real microphone RMS → waveform bar mapping.
 *
 * Mirrors `lib/audio/waveform_mapping.dart` so the floating bubble, the
 * VoiceAccept keyboard strip and the in-app Studio/Focus waveform all react
 * to the measured RMS the same way: silence settles flat, speech lifts the
 * bars, and the mapped level never leaves 0..1 (no clipping).
 */
object WaveformMath {
    /** RMS (0..1 full-scale) treated as silence / room noise (≈ -58 dBFS). */
    const val FLOOR_RMS = 0.0012f

    /** RMS at which a bar reaches full height (≈ -8 dBFS). */
    const val CEILING_RMS = 0.40f

    private const val FLOOR_DB = -58.4f
    private const val CEILING_DB = -7.96f

    fun levelFromRms(rms: Float): Float {
        if (!rms.isFinite() || rms <= FLOOR_RMS) return 0f
        if (rms >= CEILING_RMS) return 1f
        val db = 20f * log10(rms.toDouble()).toFloat()
        val t = (db - FLOOR_DB) / (CEILING_DB - FLOOR_DB)
        return t.coerceIn(0f, 1f)
    }

    /** Fast attack, slow release envelope follower. */
    fun follow(previous: Float, target: Float, attack: Float = 0.65f, release: Float = 0.22f): Float {
        val p = if (previous.isFinite()) previous.coerceIn(0f, 1f) else 0f
        val t = if (target.isFinite()) target.coerceIn(0f, 1f) else 0f
        return p + (t - p) * (if (t > p) attack else release)
    }

    /** Fraction of the strip height a bar occupies for [level] (0..1). */
    fun barHeightFraction(level: Float): Float {
        val v = if (level.isFinite()) level.coerceIn(0f, 1f) else 0f
        return 0.06f + 0.94f * v
    }
}
