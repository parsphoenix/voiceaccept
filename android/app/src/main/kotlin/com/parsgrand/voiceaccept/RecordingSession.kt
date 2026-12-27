package com.parsgrand.voiceaccept

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import org.json.JSONObject
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.max
import kotlin.math.sqrt

/**
 * Shared recording + streaming transcription session used by the IME keyboard,
 * the floating bubble and the accessibility quick-record.
 *
 * Audio is captured with AudioRecord (16 kHz mono PCM16), an energy VAD detects
 * speech endpoints, and the live path is **incremental**: only the new tail
 * window (~0.7–2.5 s with a 0.4 s overlap) is sent to whisper.cpp with greedy
 * single-segment decoding (`singleSegment = true`, `noContext = true`). The
 * repeated overlap words are trimmed by word agreement and appended to the
 * partial transcript, which is pushed to the caller every step (~0.7 s).
 * On stop/endpoint the whole segment is transcribed once more for the final
 * text.
 */
class RecordingSession(
    private val onState: (Boolean) -> Unit,
    private val onLevel: (Float) -> Unit,
    private val onPartial: (String) -> Unit,
    private val onFinal: (String) -> Unit,
    private val onError: (String) -> Unit,
) {
    companion object {
        private const val SAMPLE_RATE = 16000
        private const val MAX_SAMPLES = SAMPLE_RATE * 25 // whisper window cap
        private const val MIN_NEW_SAMPLES = (SAMPLE_RATE * 0.35).toInt()
        private const val OVERLAP_SAMPLES = (SAMPLE_RATE * 0.4).toInt()
        private const val MAX_WINDOW_SAMPLES = SAMPLE_RATE * 25 / 10 // 2.5 s
        private const val COMPACT_PROMPT_MAX = 220
    }

    private val inference = Executors.newSingleThreadExecutor { r ->
        Thread(r, "voiceaccept-session-whisper").apply { isDaemon = true }
    }
    private val inferBusy = AtomicBoolean(false)
    private val stopping = AtomicBoolean(false)

    @Volatile private var running = false
    @Volatile private var paused = false
    @Volatile private var handle: Long = 0L
    @Volatile private var handlePath: String = ""
    @Volatile private var handleThreads: Int = 4
    /** "whisper" | "tinyAsr" | "audioCpp" for the currently loaded handle. */
    @Volatile private var engineKind: String = ""
    @Volatile private var engineLangs: List<String> = emptyList()
    @Volatile private var appContext: Context? = null

    private var record: AudioRecord? = null
    private var thread: Thread? = null
    private var buffer = FloatArray(SAMPLE_RATE * 4)
    private var length = 0
    private var lastWindowEnd = 0
    private var lastPartialAt = 0L
    private var speechSamples = 0
    private var silenceSamples = 0
    private var sawSpeech = false
    private var noiseFloor = 0.004f
    private var committedText = ""
    private var lastPartialTail = emptyList<String>()
    /** Continuous mode: auto-endpoint commits a segment and keeps listening. */
    @Volatile var continuous: Boolean = false
        set(value) {
            field = value
        }

    val isRecording: Boolean get() = running
    val isPaused: Boolean get() = paused
    val isBusy: Boolean get() = inferBusy.get() || stopping.get()

    /** Pause capture: audio is discarded (not appended, not transcribed) until [resume]. */
    fun pause() {
        if (!running) return
        paused = true
        speechSamples = 0
        silenceSamples = 0
        sawSpeech = false
    }

    /** Resume capture: VAD/timers restart cleanly; final text stays seamless. */
    fun resume() {
        if (!running) return
        paused = false
        speechSamples = 0
        silenceSamples = 0
        sawSpeech = false
        lastPartialAt = System.currentTimeMillis()
    }

    private fun detectEngineKind(path: String): String {
        val runtime = DictationConfig.modelRuntime
        if (runtime == "tinyAsr" || runtime == "audioCpp") return runtime
        val base = path.lowercase().substringAfterLast('/')
        if (base.endsWith(".tzf.gz") || base.endsWith(".tzf") ||
            (base.endsWith(".gz") && !base.endsWith(".onnx.gz"))
        ) return "tinyAsr"
        if ((base.endsWith(".gguf") || base.endsWith(".ggml")) && base.contains("tinyasr")) return "audioCpp"
        if (runtime == "whisperCpp") return "whisper"
        return "whisper"
    }

    private fun freeHandle(h: Long, kind: String) {
        try {
            when (kind) {
                "tinyAsr" -> TinyAsrNative.nativeFree(h)
                "audioCpp" -> AudioCppNative.nativeFree(h)
                else -> WhisperNative.nativeFree(h)
            }
        } catch (_: Throwable) {
        }
    }

    private fun ensureEngine(): Boolean {
        val cfg = DictationConfig
        if (cfg.modelPath.isEmpty()) return false
        val kind = detectEngineKind(cfg.modelPath)
        if (handle != 0L && handlePath == cfg.modelPath && engineKind == kind) return true
        if (handle != 0L) {
            freeHandle(handle, engineKind)
            handle = 0L
        }
        handlePath = cfg.modelPath
        handleThreads = cfg.threads
        engineKind = kind
        engineLangs = emptyList()
        handle = when (kind) {
            "tinyAsr" -> {
                val ctx = appContext ?: return false
                val vad = TinyAsrPaths.ensureVad(ctx)
                if (vad.isEmpty()) 0L else {
                    val asr = try {
                        TinyAsrBridge.ensureUncompressed(cfg.modelPath)
                    } catch (_: Throwable) {
                        cfg.modelPath
                    }
                    val h = TinyAsrNative.nativeInit(asr, vad, cfg.threads)
                    if (h != 0L) engineLangs = TinyAsrBridge.parseLanguages(TinyAsrNative.nativeLanguages(h))
                    h
                }
            }
            "audioCpp" -> {
                val h = AudioCppNative.nativeInit(cfg.modelPath, cfg.threads)
                if (h != 0L) engineLangs = TinyAsrBridge.parseLanguages(AudioCppNative.nativeLanguages(h))
                h
            }
            else -> WhisperNative.nativeInit(cfg.modelPath, cfg.threads)
        }
        if (handle == 0L) engineKind = ""
        return handle != 0L
    }

    private fun transcribe(samples: FloatArray, live: Boolean, promptOverride: String? = null): String {
        if (!ensureEngine()) return ""
        val cfg = DictationConfig
        val kind = engineKind
        // v1.6.0 mic sensitivity: gentle ≤ 6 dB gain at standard, up to 15 dB
        // at «بسیار حساس»; 0 dB at «کم» (raw audio).
        val gainDb = MicSensitivityKo.maxGainDb(cfg.micSensitivity)
        val input = if (gainDb >= 0.5) CodeSwitchKo.boostQuiet(samples, gainDb) else samples
        return try {
            val beams = if (live) 1 else cfg.beamSize
            when (kind) {
                "tinyAsr" -> {
                    val lang = EngineLanguage.resolve(cfg.language, engineLangs) ?: return ""
                    val wantsSwitch = cfg.language.trim().lowercase().let {
                        it.isEmpty() || it == "auto" || it == "fa-en" || it == "codeswitch"
                    }
                    val hasFa = EngineLanguage.resolve("fa", engineLangs)
                    val hasEn = EngineLanguage.resolve("en", engineLangs)
                    if (wantsSwitch && hasFa != null && hasEn != null) {
                        val ctx = appContext
                        val lid = if (ctx != null) TinyAsrLid.ensure(ctx) else 0L
                        if (lid != 0L) return TinyAsrBridge.transcribeCodeSwitch(handle, input, beams, lid)
                    }
                    TinyAsrBridge.transcribeText(handle, input, lang, beams)
                }
                "audioCpp" -> {
                    val lang = EngineLanguage.resolve(cfg.language, engineLangs) ?: return ""
                    AudioCppBridge.transcribeText(handle, input, lang, beams)
                }
                else -> {
                    val prompt = promptOverride ?: if (live) compactPrompt(cfg.prompt) else cfg.prompt
                    val json = WhisperNative.nativeTranscribeJson(
                        handle, input, cfg.language, prompt, cfg.threads, beams,
                        if (live) 0f else cfg.temperature,
                        live, true
                    )
                    JSONObject(json).optString("text", "").trim()
                }
            }
        } catch (_: Throwable) {
            ""
        }
    }

    private fun compactPrompt(prompt: String): String {
        if (prompt.length <= COMPACT_PROMPT_MAX) return prompt
        return prompt.substring(0, COMPACT_PROMPT_MAX)
    }

    @SuppressLint("MissingPermission")
    fun start(context: Context): Boolean {
        if (running) return true
        if (context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            onError("دسترسی میکروفن داده نشده است")
            return false
        }
        if (DictationConfig.modelPath.isEmpty()) {
            onError("مدل انتخاب نشده — برنامهٔ VoiceAccept را باز کنید")
            return false
        }
        appContext = context.applicationContext
        val minBuf = AudioRecord.getMinBufferSize(SAMPLE_RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        val rec = try {
            AudioRecord(
                MediaRecorder.AudioSource.VOICE_RECOGNITION,
                SAMPLE_RATE,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                maxOf(minBuf * 2, 800 * 2 * 4)
            )
        } catch (t: Throwable) {
            onError("خطای میکروفن: ${t.message}")
            return false
        }
        if (rec.state != AudioRecord.STATE_INITIALIZED) {
            rec.release()
            onError("میکروفن آماده نشد (شاید برنامهٔ دیگری از آن استفاده می‌کند)")
            return false
        }
        record = rec
        running = true
        paused = false
        stopping.set(false)
        length = 0
        lastWindowEnd = 0
        buffer = FloatArray(SAMPLE_RATE * 4)
        lastPartialAt = 0L
        speechSamples = 0
        silenceSamples = 0
        sawSpeech = false
        noiseFloor = 0.004f
        committedText = ""
        lastPartialTail = emptyList()
        rec.startRecording()
        onState(true)

        thread = Thread({
            val shortBuf = ShortArray(800) // 50 ms
            while (running) {
                val read = try {
                    rec.read(shortBuf, 0, shortBuf.size)
                } catch (_: Throwable) {
                    -1
                }
                if (read <= 0) {
                    if (read < 0) break
                    continue
                }
                var sumSq = 0.0
                for (i in 0 until read) {
                    val v = shortBuf[i] / 32768f
                    sumSq += (v * v).toDouble()
                }
                val rms = sqrt(sumSq / read).toFloat()
                if (paused) {
                    // Paused: discard audio — nothing is appended or transcribed.
                    onLevel(0f)
                    speechSamples = 0
                    silenceSamples = 0
                    sawSpeech = false
                    continue
                }
                onLevel(WaveformMath.levelFromRms(rms))
                append(shortBuf, read)

                // Energy VAD endpointing (v1.6.0 mic sensitivity model):
                //  - standard: raw frames + classic threshold (room hum does not trigger);
                //  - above standard: frames are gently normalized and the threshold lowers;
                //  - below standard: stricter threshold, no gain.
                val sensitivity = DictationConfig.micSensitivity
                var vadRms = rms
                if (MicSensitivityKo.normalizesVadFrames(sensitivity)) {
                    vadRms = MicSensitivityKo.normalizeLevel(rms, sensitivity)
                }
                val effective = maxOf(
                    MicSensitivityKo.effectiveThreshold(DictationConfig.vadThreshold, noiseFloor, sensitivity),
                    0.003f
                )
                if (vadRms > effective) {
                    speechSamples += read
                    silenceSamples = 0
                    if (speechSamples > SAMPLE_RATE / 10) sawSpeech = true
                } else {
                    noiseFloor = noiseFloor * 0.8f + rms * 0.2f
                    if (sawSpeech) silenceSamples += read else speechSamples = 0
                }

                val now = System.currentTimeMillis()
                // Incremental tail-window inference every ~700 ms.
                if (!inferBusy.get() && sawSpeech &&
                    length - lastWindowEnd >= MIN_NEW_SAMPLES && now - lastPartialAt >= 700
                ) {
                    var start = max(0, lastWindowEnd - OVERLAP_SAMPLES)
                    if (length - start > MAX_WINDOW_SAMPLES) start = length - MAX_WINDOW_SAMPLES
                    val snapshot = buffer.copyOfRange(start, length)
                    lastWindowEnd = length
                    lastPartialAt = now
                    inferBusy.set(true)
                    inference.execute {
                        try {
                            val text = transcribe(snapshot, live = true)
                            if (text.isNotEmpty() && running) {
                                val merged = mergeOverlap(committedText, text)
                                if (merged.isNotEmpty()) {
                                    committedText = merged
                                    onPartial(DictationConfig.preprocess(merged))
                                }
                            }
                        } finally {
                            inferBusy.set(false)
                        }
                    }
                }

                if (DictationConfig.vadEnabled && sawSpeech && silenceSamples >= SAMPLE_RATE * DictationConfig.vadSilenceMs / 1000) {
                    if (continuous) {
                        // Auto-endpoint: commit this segment and keep listening.
                        finalizeSegment(auto = true)
                    } else {
                        stopInternal(context, auto = true)
                        break
                    }
                }
                if (length >= MAX_SAMPLES) {
                    if (continuous) finalizeSegment(auto = true) else {
                        stopInternal(context, auto = true)
                        break
                    }
                }
            }
        }, "voiceaccept-session-recorder").apply { isDaemon = true }
        thread?.start()
        return true
    }

    private fun words(text: String): List<String> =
        text.trim().split(Regex("\\s+")).filter { it.isNotEmpty() }

    private fun norm(w: String): String = w.lowercase().replace(Regex("^[.,!?;:،؛؟«»\"()\\[\\]]+|[.,!?;:،؛؟«»\"()\\[\\]]+$"), "")

    private fun lev(a: String, b: String): Int {
        if (a == b) return 0
        if (a.isEmpty()) return b.length
        if (b.isEmpty()) return a.length
        var prev = IntArray(b.length + 1) { it }
        for (i in 1..a.length) {
            val cur = IntArray(b.length + 1)
            cur[0] = i
            for (j in 1..b.length) {
                val cost = if (a[i - 1] == b[j - 1]) 0 else 1
                cur[j] = minOf(cur[j - 1] + 1, prev[j] + 1, prev[j - 1] + cost)
            }
            prev = cur
        }
        return prev[b.length]
    }

    private fun similar(a: String, b: String): Boolean {
        val na = norm(a)
        val nb = norm(b)
        if (na == nb) return true
        if (na.length < 3 || nb.length < 3) return false
        val d = lev(na, nb)
        val maxLen = maxOf(na.length, nb.length)
        return (d == 1 && maxLen >= 4) || (d == 2 && maxLen >= 8)
    }

    /**
     * Trims overlap words (repeated audio) between the committed text and a
     * new hypothesis. v1.6.0: also tolerates a small spelling difference on
     * the boundary word and avoids re-adding the whole hypothesis when the
     * engine re-decoded from the beginning (the v1.5.0 duplicate-text bug).
     */
    private fun mergeOverlap(committed: String, hypothesis: String): String {
        val prev = words(committed)
        val next = words(hypothesis)
        if (prev.isEmpty()) return next.joinToString(" ")
        if (next.isEmpty()) return prev.joinToString(" ")
        // Hypothesis already starts with the committed text → keep it as is.
        if (next.size >= prev.size) {
            var all = true
            for (i in prev.indices) {
                if (norm(next[i]) != norm(prev[i])) {
                    all = false
                    break
                }
            }
            if (all) return next.joinToString(" ")
        }
        val maxK = minOf(prev.size, next.size)
        var k = 0
        for (candidate in maxK downTo 1) {
            var ok = true
            var fuzzy = 0
            for (i in 0 until candidate) {
                val a = prev[prev.size - candidate + i]
                val b = next[i]
                if (norm(a) == norm(b)) continue
                if (similar(a, b)) {
                    fuzzy++
                    continue
                }
                ok = false
                break
            }
            if (!ok) continue
            if (candidate == 1 && fuzzy == 1) {
                val a = norm(prev.last())
                val b = norm(next.first())
                if (maxOf(a.length, b.length) < 5) continue
            }
            k = candidate
            break
        }
        val out = ArrayList<String>(prev.size + next.size)
        out.addAll(prev.subList(0, prev.size - k))
        out.addAll(next)
        return out.joinToString(" ")
    }

    /** Finalizes the current speech segment (endpoint or auto-flush) and keeps running. */
    private fun finalizeSegment(auto: Boolean) {
        if (!running || stopping.get() || paused) return
        val samples = buffer.copyOfRange(0, length)
        // reset segment state for the next one
        length = 0
        lastWindowEnd = 0
        speechSamples = 0
        silenceSamples = 0
        sawSpeech = false
        committedText = ""
        lastPartialTail = emptyList()
        stopping.set(true)
        inference.execute {
            try {
                if (samples.size >= SAMPLE_RATE / 5) {
                    val raw = transcribe(samples, live = false)
                    val text = DictationConfig.preprocess(raw)
                    if (text.isNotEmpty()) onFinal(text) else if (!auto) onError("متنی تشخیص داده نشد")
                }
            } catch (t: Throwable) {
                onError("رونویسی ناموفق بود: ${t.message}")
            } finally {
                stopping.set(false)
            }
        }
    }

    private fun append(shorts: ShortArray, count: Int) {
        if (length + count > buffer.size) {
            var newSize = buffer.size * 2
            while (newSize < length + count) newSize *= 2
            buffer = buffer.copyOf(minOf(newSize, MAX_SAMPLES + SAMPLE_RATE))
        }
        if (length + count > MAX_SAMPLES + SAMPLE_RATE) return
        for (i in 0 until count) {
            buffer[length++] = shorts[i] / 32768f
        }
    }

    fun stop(context: Context) = stopInternal(context, auto = false)

    private fun stopInternal(context: Context, auto: Boolean) {
        if (!running) return
        running = false
        onState(false)
        try {
            thread?.join(500)
        } catch (_: Throwable) {
        }
        thread = null
        val rec = record
        record = null
        try {
            if (rec != null) {
                if (rec.recordingState == AudioRecord.RECORDSTATE_RECORDING) rec.stop()
                rec.release()
            }
        } catch (_: Throwable) {
        }
        val finalSamples = buffer.copyOf(length)
        if (length < SAMPLE_RATE / 5) {
            if (!auto) onError("صدایی ضبط نشد")
            return
        }
        stopping.set(true)
        inference.execute {
            try {
                // Wait for an in-flight partial transcription (single-thread executor guarantees order).
                val raw = transcribe(finalSamples, live = false)
                val text = DictationConfig.preprocess(raw)
                if (text.isNotEmpty()) onFinal(text) else if (!auto) onError("متنی تشخیص داده نشد")
            } catch (t: Throwable) {
                onError("رونویسی ناموفق بود: ${t.message}")
            } finally {
                stopping.set(false)
            }
        }
    }

    fun cancel() {
        running = false
        onState(false)
        try {
            thread?.join(300)
        } catch (_: Throwable) {
        }
        thread = null
        val rec = record
        record = null
        try {
            if (rec != null) {
                if (rec.recordingState == AudioRecord.RECORDSTATE_RECORDING) rec.stop()
                rec.release()
            }
        } catch (_: Throwable) {
        }
    }

    fun release() {
        cancel()
        if (handle != 0L) {
            val h = handle
            val kind = engineKind
            handle = 0L
            inference.execute {
                try {
                    freeHandle(h, kind)
                } catch (_: Throwable) {
                }
            }
        }
        inference.shutdown()
    }
}
