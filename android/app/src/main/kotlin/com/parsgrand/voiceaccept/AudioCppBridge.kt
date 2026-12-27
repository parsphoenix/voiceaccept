package com.parsgrand.voiceaccept

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.util.concurrent.Executors

/**
 * MethodChannel bridge for the audio.cpp C API (TinyASR GGUF family). One
 * worker thread owns the handle; replies are posted on the main thread.
 */
class AudioCppBridge : MethodChannel.MethodCallHandler {

    private val executor = Executors.newSingleThreadExecutor { r ->
        Thread(r, "voiceaccept-audiocpp").apply { isDaemon = true }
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
                            val handle = AudioCppNative.nativeInit(path, threads)
                            response["handle"] = handle
                            response["version"] = try { AudioCppNative.nativeVersion() } catch (_: Throwable) { "" }
                            if (handle == 0L) {
                                response["error"] = try { AudioCppNative.nativeLastError() } catch (_: Throwable) { "" }
                                response["languages"] = emptyList<String>()
                                response["family"] = ""
                            } else {
                                response["error"] = ""
                                response["languages"] = TinyAsrBridge.parseLanguages(AudioCppNative.nativeLanguages(handle))
                                response["family"] = try { AudioCppNative.nativeFamily(handle) } catch (_: Throwable) { "tinyasr" }
                            }
                        }
                    } catch (t: Throwable) {
                        response["handle"] = 0L
                        response["error"] = t.message ?: "بارگذاری audio.cpp ناموفق بود"
                        response["languages"] = emptyList<String>()
                    }
                    main.post { result.success(response) }
                }
            }
            "free" -> {
                val handle = call.argument<Number>("handle")?.toLong() ?: 0L
                executor.execute {
                    try {
                        if (handle != 0L) AudioCppNative.nativeFree(handle)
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
                if (handle == 0L || samples == null || samples.isEmpty()) {
                    result.success(mapOf("text" to "", "language" to "", "segments" to emptyList<Map<String, Any>>()))
                    return
                }
                executor.execute {
                    try {
                        val raw = AudioCppNative.nativeTranscribeJson(handle, samples, language, beams)
                        val map = parseResult(raw)
                        val err = map["error"] as? String ?: ""
                        if (err.isNotEmpty()) {
                            main.post { result.error("audiocpp_failed", err, null) }
                        } else {
                            main.post { result.success(map) }
                        }
                    } catch (t: Throwable) {
                        main.post { result.error("audiocpp_failed", t.message ?: "audio.cpp inference failed", null) }
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    fun shutdown() {
        executor.shutdownNow()
    }

    companion object {
        fun parseResult(raw: String): HashMap<String, Any?> {
            val map = HashMap<String, Any?>()
            val segs = ArrayList<HashMap<String, Any>>()
            try {
                val obj = JSONObject(raw)
                map["error"] = obj.optString("error", "")
                map["text"] = obj.optString("text", "").trim()
                map["language"] = obj.optString("language", "")
                val arr = obj.optJSONArray("segments") ?: return map.also { it["segments"] = segs }
                for (i in 0 until arr.length()) {
                    val s = arr.optJSONObject(i) ?: continue
                    val m = HashMap<String, Any>()
                    m["t0"] = s.optLong("t0", 0L).toInt()
                    m["t1"] = s.optLong("t1", 0L).toInt()
                    m["text"] = s.optString("text", "")
                    segs.add(m)
                }
            } catch (t: Throwable) {
                map["error"] = t.message ?: "پاسخ نامعتبر audio.cpp"
            }
            map["segments"] = segs
            return map
        }

        /** Synchronous text-only helper for RecordingSession (IME/bubble path). */
        fun transcribeText(handle: Long, samples: FloatArray, language: String, beams: Int): String {
            return try {
                val raw = AudioCppNative.nativeTranscribeJson(handle, samples, language, beams)
                val map = parseResult(raw)
                if ((map["error"] as? String ?: "").isNotEmpty()) "" else (map["text"] as? String ?: "")
            } catch (_: Throwable) {
                ""
            }
        }
    }
}
