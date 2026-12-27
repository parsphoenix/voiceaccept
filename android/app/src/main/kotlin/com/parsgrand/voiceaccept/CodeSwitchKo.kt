package com.parsgrand.voiceaccept

import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/**
 * Pure-Kotlin chunker + switch rule for real Persian↔English code-switching
 * with TinyASR + tinylid (v1.5.0). Mirrors
 * `lib/inference/tinylid_code_switch.dart` so the native IME/bubble path and
 * the Flutter studio behave identically.
 */
object CodeSwitchKo {
    const val sampleRate = 16000
    const val pauseMs = 350
    /** v1.6.0: 0.8 s → 0.45 s so an isolated single English word can switch. */
    /** v1.7.0: 0.45 s → 0.40 s, aligned with the 0.40 s switch floor (see Dart mirror). */
    const val minChunkMs = 400
    const val maxChunkMs = 12000
    const val minEnglishProb = 0.55
    const val englishMargin = 1.5
    const val shortChunkMaxMs = 800
    const val shortMinProb = 0.60
    const val shortMargin = 2.5
    const val absoluteFloorRms = 0.0015
    const val noiseFloorFactor = 2.5

    data class Chunk(val start: Int, val end: Int) {
        val length: Int get() = end - start
        val durationMs: Int get() = length * 1000 / sampleRate
    }

    private fun frameRms(samples: FloatArray, hop: Int): DoubleArray {
        val count = samples.size / hop
        val out = DoubleArray(count)
        for (f in 0 until count) {
            val s = f * hop
            var sum = 0.0
            for (i in s until s + hop) sum += (samples[i] * samples[i]).toDouble()
            out[f] = sqrt(sum / hop)
        }
        return out
    }

    private fun percentile(values: DoubleArray, q: Double): Double {
        if (values.isEmpty()) return 0.0
        val sorted = values.clone()
        sorted.sort()
        val idx = ((sorted.size - 1) * q).toInt().coerceIn(0, sorted.size - 1)
        return sorted[idx]
    }

    fun buildChunks(samples: FloatArray): List<Chunk> {
        val n = samples.size
        if (n == 0) return emptyList()
        val hop = sampleRate * 10 / 1000
        val rms = frameRms(samples, hop)
        if (rms.isEmpty()) return listOf(Chunk(0, n))
        val noiseFloor = percentile(rms, 0.20)
        val loud = percentile(rms, 0.90)
        val adaptive = max(absoluteFloorRms, noiseFloor * noiseFloorFactor)
        val threshold = min(adaptive, loud * 0.45)

        val regions = ArrayList<IntArray>()
        var i = 0
        while (i < rms.size) {
            if (rms[i] > threshold) {
                val start = i
                while (i < rms.size && rms[i] > threshold) i++
                regions.add(intArrayOf(start, i))
            } else {
                i++
            }
        }
        if (regions.isEmpty()) return emptyList()

        val pauseSamples = sampleRate * pauseMs / 1000
        val merged = ArrayList<IntArray>()
        merged.add(intArrayOf(regions[0][0], regions[0][1]))
        for (r in 1 until regions.size) {
            val gap = (regions[r][0] - merged.last()[1]) * hop
            if (gap < pauseSamples) {
                merged.last()[1] = regions[r][1]
            } else {
                merged.add(intArrayOf(regions[r][0], regions[r][1]))
            }
        }

        val pad = sampleRate * 50 / 1000
        var segments = ArrayList<IntArray>()
        for (m in merged) {
            val s = max(0, m[0] * hop - pad)
            val e = min(n, m[1] * hop + pad)
            segments.add(intArrayOf(s, e))
        }

        val minSamples = sampleRate * minChunkMs / 1000
        val mergedShort = ArrayList<IntArray>()
        for (seg in segments) {
            if (mergedShort.isNotEmpty()) {
                val prev = mergedShort.last()
                val prevShort = prev[1] - prev[0] < minSamples
                val segShort = seg[1] - seg[0] < minSamples
                if (prevShort || segShort) {
                    prev[1] = seg[1]
                    continue
                }
            }
            mergedShort.add(intArrayOf(seg[0], seg[1]))
        }
        segments = mergedShort

        val maxSamples = sampleRate * maxChunkMs / 1000
        val out = ArrayList<Chunk>()
        for (seg in segments) {
            var s = seg[0]
            var e = seg[1]
            while (e - s > maxSamples) {
                val lo = s + (maxSamples * 0.6).toInt()
                val hi = min(e, s + maxSamples)
                val loF = lo / hop
                val hiF = min(rms.size, hi / hop)
                var cut = s + maxSamples
                if (hiF > loF) {
                    var best = loF
                    for (f in loF + 1 until hiF) {
                        if (rms[f] < rms[best]) best = f
                    }
                    cut = best * hop
                }
                if (cut <= s) cut = s + maxSamples
                out.add(Chunk(s, cut))
                s = cut
            }
            out.add(Chunk(s, e))
        }
        return out.filter { it.end > it.start }
    }

    fun shouldPreferEnglish(
        probs: Map<String, Double>,
        minProb: Double = minEnglishProb,
        margin: Double = englishMargin,
    ): Boolean {
        val en = probs["en"] ?: 0.0
        val fa = probs["fa"] ?: 0.0
        if (en < minProb) return false
        return en >= fa * margin
    }

    /** Legacy rule (≥ 0.8 s chunks). Kept for compatibility. */
    fun shouldSwitchChunk(chunk: Chunk, probs: Map<String, Double>): Boolean {
        if (chunk.durationMs < shortChunkMaxMs) return false
        return shouldPreferEnglish(probs)
    }

    /** v1.6.0 decision mirroring CodeSwitchPass.shouldSwitchForChunk. */
    fun shouldSwitchForChunk(chunk: Chunk, probs: Map<String, Double>): Boolean {
        if (chunk.durationMs < 400) return false
        if (chunk.durationMs < shortChunkMaxMs) {
            return shouldPreferEnglish(probs, minProb = shortMinProb, margin = shortMargin)
        }
        return shouldPreferEnglish(probs)
    }

    /**
     * Adaptive pre-ASR gain (quiet voice) — same rule as
     * lib/audio/adaptive_gain.dart and QuietVoiceGain.process.
     * [maxGainDb] comes from the v1.6.0 mic sensitivity slider (≤ 6 dB at
     * standard, up to 15 dB at «بسیار حساس»).
     */
    fun boostQuiet(samples: FloatArray, maxGainDb: Double = QuietVoiceGain.DEFAULT_MAX_GAIN_DB): FloatArray {
        if (samples.isEmpty()) return samples
        if (maxGainDb < 0.5) return samples.copyOf()
        return QuietVoiceGain.process(samples, maxGainDb = maxGainDb)
    }

    fun isSilent(samples: FloatArray, threshold: Float = 0.0008f): Boolean {
        if (samples.isEmpty()) return true
        for (v in samples) if (abs(v) > threshold) return false
        return true
    }
}
