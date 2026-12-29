package com.parsgrand.voiceaccept

import android.content.Context
import java.io.File

/**
 * JNI declarations for libvoicetinyasr.so — the native TinyASR Rust library
 * (dkaraush/tinyasr, C API) built for arm64-v8a and armeabi-v7a.
 */
object TinyAsrNative {
    init {
        System.loadLibrary("voicetinyasr")
    }

    external fun nativeVersion(): Int
    external fun nativeLastError(): String
    external fun nativeInit(asrPath: String, vadPath: String, threads: Int): Long
    external fun nativeFree(handle: Long)
    external fun nativeLanguages(handle: Long): String
    external fun nativeTranscribeJson(handle: Long, samples: FloatArray, language: String, beams: Int): String

    /** v2.1.1: same as [nativeTranscribeJson] plus context/hotword biasing (score clamped <= 7.0). */
    external fun nativeTranscribeJsonCtx(
        handle: Long,
        samples: FloatArray,
        language: String,
        beams: Int,
        context: String,
        contextScore: Float,
    ): String

    /** Live/session decode using tinyasr_session_push/finish (partial events). */
    external fun nativeTranscribeLiveJson(handle: Long, samples: FloatArray, language: String, beams: Int): String

    /** v2.1.1: live/session decode with context biasing (`tinyasr_session_set_context`). */
    external fun nativeTranscribeLiveJsonCtx(
        handle: Long,
        samples: FloatArray,
        language: String,
        beams: Int,
        context: String,
        contextScore: Float,
    ): String

    // ---- tinylid (spoken language identification, bundled tinylid.bin) ----
    external fun nativeLidInit(modelBytes: ByteArray, vadPath: String?): Long
    external fun nativeLidFree(handle: Long)
    external fun nativeLidLanguages(handle: Long): String
    external fun nativeLidPredictJson(
        handle: Long,
        samples: FloatArray,
        sampleRate: Int,
        exact: Boolean,
        candidates: String?,
        useVad: Boolean,
    ): String
    external fun nativeLidDetectJson(handle: Long, samples: FloatArray, candidates: String?, useVad: Boolean): String

    /** v2.2.0: milliseconds of Silero-VAD speech inside [samples] (tinylid_speech). Negative when unavailable. */
    external fun nativeLidSpeechMs(handle: Long, samples: FloatArray): Int
}

/**
 * Locates (and if needed extracts) the small Silero VAD ONNX file that the
 * TinyASR native library requires next to the .tzf model. The file ships in the
 * APK as the Flutter asset `assets/models/silero_vad.onnx` (MIT, from
 * TelegramMessenger/TinyASR).
 */
object TinyAsrPaths {
    @Volatile var vadPath: String = ""

    @Synchronized
    fun ensureVad(ctx: Context): String {
        val existing = vadPath
        if (existing.isNotEmpty() && File(existing).exists() && File(existing).length() > 0) return existing
        val out = File(ctx.filesDir, "silero_vad.onnx")
        if (!out.exists() || out.length() == 0L) {
            val tmp = File(ctx.filesDir, "silero_vad.onnx.tmp")
            val assets = ctx.assets
            val candidates = listOf(
                "flutter_assets/assets/models/silero_vad.onnx",
                "assets/models/silero_vad.onnx",
                "models/silero_vad.onnx",
            )
            var opened = false
            for (name in candidates) {
                try {
                    assets.open(name).use { input ->
                        tmp.outputStream().buffered(1 shl 16).use { output -> input.copyTo(output) }
                    }
                    opened = true
                    break
                } catch (_: Throwable) {
                }
            }
            if (!opened) return ""
            if (out.exists()) out.delete()
            if (!tmp.renameTo(out)) {
                tmp.copyTo(out, overwrite = true)
                tmp.delete()
            }
        }
        vadPath = out.absolutePath
        return vadPath
    }

    @Volatile private var lidBytes: ByteArray? = null

    /**
     * Reads the bundled tinylid.bin (4.4 MB, TelemetrMessenger/TinyASR) from the
     * Flutter assets once. Returns null when the asset is missing.
     */
    @Synchronized
    fun ensureLidModel(ctx: Context): ByteArray? {
        lidBytes?.let { return it }
        val assets = ctx.assets
        val candidates = listOf(
            "flutter_assets/assets/models/tinylid.bin",
            "assets/models/tinylid.bin",
            "models/tinylid.bin",
        )
        for (name in candidates) {
            try {
                assets.open(name).use { input ->
                    val bytes = input.readBytes()
                    if (bytes.isNotEmpty()) {
                        lidBytes = bytes
                        return bytes
                    }
                }
            } catch (_: Throwable) {
            }
        }
        return null
    }
}

/** Language resolution shared by the native (Kotlin RecordingSession) path. */
object EngineLanguage {
    private val fa = setOf("fa", "fa-ir", "fas", "per", "pes", "persian", "farsi", "فارسی")
    private val en = setOf("en", "en-us", "en-gb", "eng", "english")

    private fun pick(available: List<String>, targets: Set<String>): String? {
        val lower = available.map { it.lowercase() }
        for (i in available.indices) if (targets.contains(lower[i])) return available[i]
        for (i in available.indices) {
            val code = lower[i]
            for (t in targets) {
                if (code.startsWith("$t-") || code.startsWith("${t}_")) return available[i]
            }
        }
        return null
    }

    /** Mirrors lib/inference/tiny_asr_language.dart. Returns null on mismatch. */
    fun resolve(requested: String, available: List<String>): String? {
        if (available.isEmpty()) return null
        val req = requested.trim().lowercase()
        if (req.isEmpty() || req == "auto") {
            return pick(available, fa) ?: available.first()
        }
        if (req == "fa-en" || req == "codeswitch") {
            return pick(available, fa) ?: pick(available, en) ?: available.first()
        }
        if (fa.contains(req)) return pick(available, fa)
        if (en.contains(req)) return pick(available, en)
        pick(available, setOf(req))?.let { return it }
        return pick(available, setOf(req.split('-', '_').first()))
    }
}
