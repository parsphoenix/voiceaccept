package com.parsgrand.voiceaccept

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.concurrent.Executors
import java.util.zip.GZIPInputStream

/**
 * MethodChannel bridge for the TinyASR native engine (.tzf.gz / .tzf packs).
 * One worker thread owns the non-thread-safe native model; replies are posted
 * back on the main thread.
 */
class TinyAsrBridge(private val context: Context) : MethodChannel.MethodCallHandler {

    private val executor = Executors.newSingleThreadExecutor { r ->
        Thread(r, "voiceaccept-tinyasr").apply { isDaemon = true }
    }
    private val main = Handler(Looper.getMainLooper())

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "init" -> {
                val path = call.argument<String>("path") ?: ""
                val threads = call.argument<Int>("threads") ?: 4
                executor.execute {
                    val response = HashMap<String, Any?>()
                    try {
                        if (path.isEmpty()) {
                            response["handle"] = 0L
                            response["error"] = "مسیر فایل مدل خالی است"
                            response["languages"] = emptyList<String>()
                        } else {
                            val vad = TinyAsrPaths.ensureVad(context)
                            if (vad.isEmpty()) {
                                response["handle"] = 0L
                                response["error"] = "فایل silero_vad.onnx در بستهٔ برنامه پیدا نشد"
                                response["languages"] = emptyList<String>()
                            } else {
                                val asrPath = ensureUncompressed(path)
                                val handle = TinyAsrNative.nativeInit(asrPath, vad, threads)
                                response["handle"] = handle
                                response["version"] = try { TinyAsrNative.nativeVersion() } catch (_: Throwable) { 0 }
                                if (handle == 0L) {
                                    response["error"] = try { TinyAsrNative.nativeLastError() } catch (_: Throwable) { "" }
                                    response["languages"] = emptyList<String>()
                                } else {
                                    response["error"] = ""
                                    response["languages"] = parseLanguages(TinyAsrNative.nativeLanguages(handle))
                                }
                            }
                        }
                    } catch (t: Throwable) {
                        response["handle"] = 0L
                        response["error"] = t.message ?: "بارگذاری TinyASR ناموفق بود"
                        response["languages"] = emptyList<String>()
                    }
                    main.post { result.success(response) }
                }
            }
            "free" -> {
                val handle = call.argument<Number>("handle")?.toLong() ?: 0L
                executor.execute {
                    try {
                        if (handle != 0L) TinyAsrNative.nativeFree(handle)
                    } catch (_: Throwable) {
                    }
                    main.post { result.success(null) }
                }
            }
            "transcribe" -> {
                val handle = call.argument<Number>("handle")?.toLong() ?: 0L
                val samples = call.argument<FloatArray>("samples")
                val language = call.argument<String>("language") ?: "auto"
                val beams = call.argument<Int>("beamSize") ?: 1
                val live = call.argument<Boolean>("live") ?: false
                // v2.1.1: optional context biasing (Lombalo bilingual mode / dictionary terms)
                val context = call.argument<String>("context") ?: ""
                val rawContextScore = (call.argument<Number>("contextScore")?.toDouble() ?: 0.0)
                val contextScore = when {
                    rawContextScore.isNaN() || rawContextScore <= 0.0 -> 0.0f
                    rawContextScore > 7.0 -> 7.0f
                    else -> rawContextScore.toFloat()
                }
                val useContext = context.isNotBlank() && contextScore > 0.0f
                if (handle == 0L || samples == null || samples.isEmpty()) {
                    result.success(mapOf("text" to "", "language" to "", "segments" to emptyList<Map<String, Any>>()))
                    return
                }
                executor.execute {
                    try {
                        var raw = if (live) {
                            try {
                                if (useContext) {
                                    TinyAsrNative.nativeTranscribeLiveJsonCtx(
                                        handle, samples, language, beams, context, contextScore
                                    )
                                } else {
                                    TinyAsrNative.nativeTranscribeLiveJson(handle, samples, language, beams)
                                }
                            } catch (_: Throwable) {
                                ""
                            }
                        } else ""
                        if (raw.isEmpty() || (parseResult(raw)["text"] as? String ?: "").isEmpty()) {
                            raw = if (useContext) {
                                TinyAsrNative.nativeTranscribeJsonCtx(
                                    handle, samples, language, beams, context, contextScore
                                )
                            } else {
                                TinyAsrNative.nativeTranscribeJson(handle, samples, language, beams)
                            }
                        }
                        val map = parseResult(raw)
                        val err = map["error"] as? String ?: ""
                        if (err.isNotEmpty()) {
                            main.post { result.error("tinyasr_failed", err, null) }
                        } else {
                            main.post { result.success(map) }
                        }
                    } catch (t: Throwable) {
                        main.post { result.error("tinyasr_failed", t.message ?: "TinyASR inference failed", null) }
                    }
                }
            }
            // ---- tinylid (language ID for real code-switching) ------------
            "lidInit" -> {
                executor.execute {
                    val response = HashMap<String, Any?>()
                    try {
                        val h = TinyAsrLid.ensure(context)
                        response["handle"] = h
                        response["error"] = if (h == 0L) "tinylid model unavailable" else ""
                    } catch (t: Throwable) {
                        response["handle"] = 0L
                        response["error"] = t.message ?: "tinylid init failed"
                    }
                    main.post { result.success(response) }
                }
            }
            "lidFree" -> {
                val handle = call.argument<Number>("handle")?.toLong() ?: 0L
                executor.execute {
                    try {
                        // The process-wide tinylid instance (TinyAsrLid) is shared
                        // with the native IME/bubble RecordingSession and stays
                        // cached (4.4 MB) for the whole process lifetime; only a
                        // non-shared handle is freed here.
                        if (handle != 0L && handle != TinyAsrLid.rawHandle) {
                            TinyAsrNative.nativeLidFree(handle)
                        }
                    } catch (_: Throwable) {
                    }
                    main.post { result.success(null) }
                }
            }
            "lidPredict" -> {
                val handle = call.argument<Number>("handle")?.toLong() ?: 0L
                val samples = call.argument<FloatArray>("samples") ?: FloatArray(0)
                val candidates = call.argument<String>("candidates") ?: "fa,en"
                val exact = call.argument<Boolean>("exact") ?: false
                val useVad = call.argument<Boolean>("useVad") ?: true
                if (handle == 0L || samples.isEmpty()) {
                    result.success(mapOf("error" to "", "probs" to emptyMap<String, Double>()))
                    return
                }
                executor.execute {
                    try {
                        val json = TinyAsrNative.nativeLidPredictJson(handle, samples, 16000, exact, candidates, useVad)
                        val obj = JSONObject(json)
                        val probs = HashMap<String, Double>()
                        val pObj = obj.optJSONObject("probs")
                        if (pObj != null) {
                            val keys = pObj.keys()
                            while (keys.hasNext()) {
                                val k = keys.next()
                                probs[k.lowercase()] = pObj.optDouble(k, 0.0)
                            }
                        }
                        val out = HashMap<String, Any?>()
                        out["error"] = obj.optString("error", "")
                        out["probs"] = probs
                        main.post { result.success(out) }
                    } catch (t: Throwable) {
                        main.post { result.success(mapOf("error" to (t.message ?: ""), "probs" to emptyMap<String, Double>())) }
                    }
                }
            }
            // v2.2.0: VAD speech milliseconds for the Smart Mixed pipeline.
            "lidSpeechMs" -> {
                val handle = call.argument<Number>("handle")?.toLong() ?: 0L
                val samples = call.argument<FloatArray>("samples") ?: FloatArray(0)
                if (handle == 0L || samples.isEmpty()) {
                    result.success(0)
                    return
                }
                executor.execute {
                    val ms = try {
                        TinyAsrNative.nativeLidSpeechMs(handle, samples)
                    } catch (_: Throwable) {
                        -1
                    }
                    main.post { result.success(if (ms < 0) 0 else ms) }
                }
            }
            else -> result.notImplemented()
        }
    }

    fun shutdown() {
        executor.shutdownNow()
    }

    companion object {
        private val lock = Any()

        /** Gunzips a `.tzf.gz`/`.gz` model once, next to the original file. */
        fun ensureUncompressed(path: String): String {
            synchronized(lock) {
                if (!path.lowercase().endsWith(".gz")) return path
                val out = File(path.substring(0, path.length - 3))
                if (out.exists() && out.length() > 0) return out.absolutePath
                val parent = out.parentFile ?: File("/")
                parent.mkdirs()
                val tmp = File(parent, out.name + ".tmp")
                GZIPInputStream(File(path).inputStream().buffered(1 shl 16)).use { input ->
                    tmp.outputStream().buffered(1 shl 16).use { output -> input.copyTo(output) }
                }
                if (out.exists()) out.delete()
                if (!tmp.renameTo(out)) {
                    tmp.copyTo(out, overwrite = true)
                    tmp.delete()
                }
                return out.absolutePath
            }
        }

        fun parseLanguages(json: String?): List<String> {
            val out = ArrayList<String>()
            try {
                val arr = JSONArray(json ?: "[]")
                for (i in 0 until arr.length()) {
                    val s = arr.optString(i, "").trim()
                    if (s.isNotEmpty()) out.add(s)
                }
            } catch (_: Throwable) {
            }
            return out
        }

        /** Turns the native JSON (pieces of JSON arrays) into the Flutter map. */
        fun parseResult(raw: String): HashMap<String, Any?> {
            val map = HashMap<String, Any?>()
            val segs = ArrayList<HashMap<String, Any>>()
            val sb = StringBuilder()
            try {
                val obj = JSONObject(raw)
                map["error"] = obj.optString("error", "")
                map["language"] = obj.optString("language", "")
                val pieces = obj.optJSONArray("pieces") ?: JSONArray()
                for (i in 0 until pieces.length()) {
                    val inner = pieces.optString(i, "[]")
                    val arr = JSONArray(inner)
                    for (j in 0 until arr.length()) {
                        val item = arr.optJSONObject(j) ?: continue
                        val text = item.optString("text", "").trim()
                        if (text.isEmpty()) continue
                        if (sb.isNotEmpty()) sb.append(' ')
                        sb.append(text)
                        val t0 = (item.optDouble("start", 0.0) * 1000.0).toLong().coerceAtLeast(0L)
                        val t1 = (item.optDouble("end", 0.0) * 1000.0).toLong().coerceAtLeast(t0)
                        val m = HashMap<String, Any>()
                        m["t0"] = t0.toInt()
                        m["t1"] = t1.toInt()
                        m["text"] = text
                        segs.add(m)
                    }
                }
            } catch (t: Throwable) {
                map["error"] = t.message ?: "پاسخ نامعتبر TinyASR"
            }
            map["text"] = sb.toString().trim()
            map["segments"] = segs
            return map
        }

        /** Synchronous text-only helper for RecordingSession (IME/bubble path). */
        fun transcribeText(handle: Long, samples: FloatArray, language: String, beams: Int): String {
            return try {
                val raw = TinyAsrNative.nativeTranscribeJson(handle, samples, language, beams)
                val map = parseResult(raw)
                if ((map["error"] as? String ?: "").isNotEmpty()) "" else (map["text"] as? String ?: "")
            } catch (_: Throwable) {
                ""
            }
        }

        /**
         * Real code-switching for the native IME / bubble path (v1.5.0).
         * Mirrors lib/inference/tinylid_code_switch.dart: cut the PCM into
         * speech chunks, ask tinylid per chunk, decode English chunks in `en`
         * and Persian chunks in `fa`. Falls back to one plain `fa` decode when
         * no chunk switches (or when tinylid is unavailable).
         */
        fun transcribeCodeSwitch(handle: Long, samples: FloatArray, beams: Int, lidHandle: Long): String {
            if (samples.isEmpty()) return ""
            if (lidHandle == 0L) return transcribeText(handle, samples, "fa", beams)
            return try {
                val chunks = CodeSwitchKo.buildChunks(samples)
                if (chunks.isEmpty()) return transcribeText(handle, samples, "fa", beams)
                val langs = ArrayList<String>(chunks.size)
                var anyEn = false
                for (c in chunks) {
                    val slice = samples.copyOfRange(c.start, c.end)
                    val probs = TinyAsrLid.predict(lidHandle, slice, "fa,en", exact = false, useVad = true)
                    val en = CodeSwitchKo.shouldSwitchForChunk(c, probs)
                    if (en) anyEn = true
                    langs.add(if (en) "en" else "fa")
                }
                if (!anyEn) return transcribeText(handle, samples, "fa", beams)
                val parts = ArrayList<String>()
                var i = 0
                while (i < chunks.size) {
                    val lang = langs[i]
                    var j = i
                    // Merge adjacent chunks of the same language (v1.6.0).
                    while (j + 1 < chunks.size && langs[j + 1] == lang) j++
                    val start = chunks[i].start
                    val end = chunks[j].end
                    if (end - start < CodeSwitchKo.sampleRate / 5) {
                        i = j + 1
                        continue
                    }
                    val slice = samples.copyOfRange(start, end)
                    val t = transcribeText(handle, slice, lang, beams)
                    if (t.isNotBlank()) parts.add(t.trim())
                    i = j + 1
                }
                parts.joinToString(" ")
            } catch (_: Throwable) {
                transcribeText(handle, samples, "fa", beams)
            }
        }
    }
}
