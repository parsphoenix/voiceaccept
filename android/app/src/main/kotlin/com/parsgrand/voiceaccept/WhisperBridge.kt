package com.parsgrand.voiceaccept

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.util.concurrent.Executors

/**
 * MethodChannel bridge for whisper.cpp inference. All native calls run on a
 * single worker thread (whisper contexts are not thread-safe) and reply back
 * on the main thread.
 */
class WhisperBridge : MethodChannel.MethodCallHandler {

    private val executor = Executors.newSingleThreadExecutor { r ->
        Thread(r, "voiceaccept-whisper").apply { isDaemon = true }
    }
    private val main = Handler(Looper.getMainLooper())

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "init" -> {
                val path = call.argument<String>("path") ?: ""
                val threads = call.argument<Int>("threads") ?: 4
                executor.execute {
                    val handle = try {
                        if (path.isEmpty()) 0L else WhisperNative.nativeInit(path, threads)
                    } catch (t: Throwable) {
                        0L
                    }
                    main.post { result.success(handle) }
                }
            }
            "free" -> {
                val handle = call.argument<Number>("handle")?.toLong() ?: 0L
                executor.execute {
                    try {
                        if (handle != 0L) WhisperNative.nativeFree(handle)
                    } catch (_: Throwable) {
                    }
                    main.post { result.success(null) }
                }
            }
            "transcribe" -> {
                val handle = call.argument<Number>("handle")?.toLong() ?: 0L
                val samples = call.argument<FloatArray>("samples")
                val language = call.argument<String>("language") ?: "auto"
                val prompt = call.argument<String>("prompt") ?: ""
                val threads = call.argument<Int>("threads") ?: 4
                val beamSize = call.argument<Int>("beamSize") ?: 1
                val temperature = call.argument<Double>("temperature")?.toFloat() ?: 0f
                val singleSegment = call.argument<Boolean>("singleSegment") ?: false
                val noContext = call.argument<Boolean>("noContext") ?: true
                if (handle == 0L || samples == null || samples.isEmpty()) {
                    result.success(mapOf("text" to "", "language" to "", "segments" to emptyList<Map<String, Any>>()))
                    return
                }
                executor.execute {
                    val response = HashMap<String, Any?>()
                    try {
                        val json = WhisperNative.nativeTranscribeJson(
                            handle, samples, language, prompt, threads, beamSize, temperature,
                            singleSegment, noContext
                        )
                        val obj = JSONObject(json)
                        response["text"] = obj.optString("text", "")
                        response["language"] = obj.optString("language", "")
                        val segs = ArrayList<HashMap<String, Any>>()
                        val arr = obj.optJSONArray("segments")
                        if (arr != null) {
                            for (i in 0 until arr.length()) {
                                val s = arr.optJSONObject(i) ?: continue
                                val m = HashMap<String, Any>()
                                m["t0"] = s.optLong("t0", 0L).toInt()
                                m["t1"] = s.optLong("t1", 0L).toInt()
                                m["text"] = s.optString("text", "")
                                segs.add(m)
                            }
                        }
                        response["segments"] = segs
                    } catch (t: Throwable) {
                        main.post { result.error("whisper_failed", t.message ?: "Native inference failed", null) }
                        return@execute
                    }
                    main.post { result.success(response) }
                }
            }
            "systemInfo" -> {
                executor.execute {
                    val info = try {
                        WhisperNative.nativeSystemInfo()
                    } catch (t: Throwable) {
                        ""
                    }
                    main.post { result.success(info) }
                }
            }
            else -> result.notImplemented()
        }
    }

    fun shutdown() {
        executor.shutdownNow()
    }
}
