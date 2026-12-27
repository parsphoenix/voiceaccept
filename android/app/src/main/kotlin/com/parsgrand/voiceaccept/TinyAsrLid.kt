package com.parsgrand.voiceaccept

import android.content.Context
import org.json.JSONObject

/**
 * Process-wide tinylid handle used by the native IME/bubble recording path
 * (RecordingSession) for real Persian↔English code-switching with TinyASR.
 *
 * The model is loaded lazily from the bundled `assets/models/tinylid.bin`
 * (TelegramMessenger/TinyASR, ~4.4 MB) and kept loaded for the whole process.
 */
object TinyAsrLid {
    @Volatile private var handle: Long = 0L
    @Volatile private var tried = false

    @Synchronized
    fun ensure(ctx: Context): Long {
        if (handle != 0L) return handle
        if (tried) return 0L
        tried = true
        val bytes = TinyAsrPaths.ensureLidModel(ctx) ?: return 0L
        val vad = try {
            TinyAsrPaths.ensureVad(ctx)
        } catch (_: Throwable) {
            ""
        }
        val h = try {
            TinyAsrNative.nativeLidInit(bytes, if (vad.isEmpty()) null else vad)
        } catch (_: Throwable) {
            0L
        }
        handle = h
        return h
    }

    /** Raw model handle; 0 when unavailable. */
    val rawHandle: Long get() = handle

    /** Probabilities restricted to [candidates] (e.g. "fa,en"). */
    fun predict(
        handle: Long,
        samples: FloatArray,
        candidates: String = "fa,en",
        exact: Boolean = false,
        useVad: Boolean = true,
    ): Map<String, Double> {
        if (handle == 0L || samples.isEmpty()) return emptyMap()
        return try {
            val json = TinyAsrNative.nativeLidPredictJson(handle, samples, 16000, exact, candidates, useVad)
            val obj = JSONObject(json)
            val probs = obj.optJSONObject("probs") ?: return emptyMap()
            val out = HashMap<String, Double>()
            val keys = probs.keys()
            while (keys.hasNext()) {
                val k = keys.next()
                out[k.lowercase()] = probs.optDouble(k, 0.0)
            }
            out
        } catch (_: Throwable) {
            emptyMap()
        }
    }

    /** tinylid_detect answer: Pair(lang, p) or null when no speech / no candidate. */
    fun detect(handle: Long, samples: FloatArray, candidates: String = "fa,en", useVad: Boolean = true): Pair<String, Double>? {
        if (handle == 0L || samples.isEmpty()) return null
        return try {
            val json = TinyAsrNative.nativeLidDetectJson(handle, samples, candidates, useVad)
            val obj = JSONObject(json)
            if (obj.optInt("found", 0) != 1) return null
            val lang = obj.optString("lang", "").lowercase()
            if (lang.isEmpty()) null else Pair(lang, obj.optDouble("p", 0.0))
        } catch (_: Throwable) {
            null
        }
    }

    @Synchronized
    fun release() {
        val h = handle
        handle = 0L
        tried = false
        if (h != 0L) {
            try {
                TinyAsrNative.nativeLidFree(h)
            } catch (_: Throwable) {
            }
        }
    }
}

/**
 * Adaptive pre-ASR gain for quiet voices (shared by the native IME/bubble path;
 * mirrors lib/audio/adaptive_gain.dart).
 *
 *  - pure silence / very low background noise stays untouched (noise gate),
 *  - quiet speech is lifted toward [targetRms] up to [maxGainDb],
 *  - loud spikes are soft-limited below [ceiling] so nothing clips.
 */
object QuietVoiceGain {
    const val DEFAULT_TARGET_RMS = 0.10f
    const val DEFAULT_MAX_GAIN_DB = 15.0
    const val DEFAULT_NOISE_GATE = 0.0018f
    const val DEFAULT_CEILING = 0.95f

    fun rms(samples: FloatArray): Float {
        if (samples.isEmpty()) return 0f
        var sum = 0.0
        for (v in samples) sum += (v * v).toDouble()
        return kotlin.math.sqrt(sum / samples.size).toFloat()
    }

    fun gainFor(
        rmsValue: Float,
        targetRms: Float = DEFAULT_TARGET_RMS,
        maxGainDb: Double = DEFAULT_MAX_GAIN_DB,
        noiseGate: Float = DEFAULT_NOISE_GATE,
    ): Float {
        if (rmsValue < noiseGate || rmsValue <= 1e-7f) return 1f
        val wanted = targetRms / rmsValue
        val maxGain = Math.pow(10.0, maxGainDb / 20.0).toFloat()
        return wanted.coerceAtLeast(1f).coerceAtMost(maxGain)
    }

    private fun softLimit(z: Float, ceiling: Float): Float {
        val knee = ceiling * 0.72f
        val a = kotlin.math.abs(z)
        if (a <= knee) return z
        val over = (a - knee) / (ceiling - knee)
        val limited = knee + (ceiling - knee) * kotlin.math.tanh(over.toDouble()).toFloat()
        return if (z < 0f) -limited else limited
    }

    /** Returns a new boosted copy; the input is never modified. */
    fun process(
        samples: FloatArray,
        targetRms: Float = DEFAULT_TARGET_RMS,
        maxGainDb: Double = DEFAULT_MAX_GAIN_DB,
        noiseGate: Float = DEFAULT_NOISE_GATE,
        ceiling: Float = DEFAULT_CEILING,
    ): FloatArray {
        if (samples.isEmpty()) return samples
        val level = rms(samples)
        if (level < noiseGate) return samples.copyOf()
        val gain = gainFor(level, targetRms, maxGainDb, noiseGate)
        if (gain <= 1.01f) return samples.copyOf()
        val out = FloatArray(samples.size)
        for (i in samples.indices) out[i] = softLimit(samples[i] * gain, ceiling)
        return out
    }
}
