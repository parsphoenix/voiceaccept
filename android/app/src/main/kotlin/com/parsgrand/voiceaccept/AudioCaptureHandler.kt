package com.parsgrand.voiceaccept

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.sqrt

/**
 * 16 kHz mono 16-bit PCM live microphone capture via AudioRecord.
 * Streams Float32 chunks + RMS over EventChannel to Dart every 50 ms.
 */
class AudioCaptureHandler(
    private val context: Context,
    private val activity: MainActivity,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    companion object {
        const val REQUEST_MIC = 1001
        const val CHUNK_SAMPLES = 800 // 50 ms at 16 kHz
    }

    private val main = Handler(Looper.getMainLooper())
    private var eventSink: EventChannel.EventSink? = null

    @Volatile
    private var running = false
    private var record: AudioRecord? = null
    private var captureThread: Thread? = null
    private var pendingPermissionResult: MethodChannel.Result? = null

    private fun hasPermission(): Boolean {
        return context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "hasPermission" -> result.success(hasPermission())
            "requestPermission" -> {
                if (hasPermission()) {
                    result.success(true)
                    return
                }
                if (pendingPermissionResult != null) {
                    result.success(false)
                    return
                }
                pendingPermissionResult = result
                activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), REQUEST_MIC)
            }
            "start" -> {
                val sampleRate = call.argument<Int>("sampleRate") ?: 16000
                try {
                    startCapture(sampleRate)
                    result.success(sampleRate)
                } catch (t: Throwable) {
                    result.error("audio_start_failed", t.message ?: "AudioRecord failed to start", null)
                }
            }
            "stop" -> {
                stopCapture()
                result.success(null)
            }
            "isRecording" -> result.success(running)
            else -> result.notImplemented()
        }
    }

    fun onPermissionResult(requestCode: Int, granted: Boolean) {
        if (requestCode != REQUEST_MIC) return
        val pending = pendingPermissionResult
        pendingPermissionResult = null
        main.post { pending?.success(granted && hasPermission()) }
    }

    fun release() {
        stopCapture()
        eventSink = null
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    @SuppressLint("MissingPermission")
    @Synchronized
    private fun startCapture(sampleRate: Int) {
        if (running) return
        if (!hasPermission()) {
            throw SecurityException("RECORD_AUDIO permission is required")
        }
        val minBuffer = AudioRecord.getMinBufferSize(
            sampleRate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT
        )
        if (minBuffer <= 0) throw IllegalStateException("AudioRecord buffer size unavailable")
        val bufferBytes = maxOf(minBuffer * 2, CHUNK_SAMPLES * 2 * 4)

        val recorder = AudioRecord(
            MediaRecorder.AudioSource.VOICE_RECOGNITION,
            sampleRate,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
            bufferBytes,
        )
        if (recorder.state != AudioRecord.STATE_INITIALIZED) {
            recorder.release()
            throw IllegalStateException("AudioRecord could not be initialized")
        }
        record = recorder
        running = true
        recorder.startRecording()

        captureThread = Thread({
            var seq = 0
            val shortBuf = ShortArray(CHUNK_SAMPLES)
            while (running) {
                val read = try {
                    recorder.read(shortBuf, 0, shortBuf.size)
                } catch (_: Throwable) {
                    -1
                }
                if (read <= 0) {
                    if (read < 0) break
                    continue
                }
                val floats = FloatArray(read)
                var sumSq = 0.0
                for (i in 0 until read) {
                    val v = shortBuf[i] / 32768.0f
                    floats[i] = v
                    sumSq += (v * v).toDouble()
                }
                val rms = sqrt(sumSq / read).toFloat()
                seq++
                val payload = HashMap<String, Any>()
                payload["type"] = "samples"
                payload["data"] = floats
                payload["rms"] = rms.toDouble()
                payload["seq"] = seq
                val sink = eventSink
                if (sink != null) {
                    main.post {
                        try {
                            eventSink?.success(payload)
                        } catch (_: Throwable) {
                        }
                    }
                }
            }
        }, "voiceaccept-audio").apply { isDaemon = true }
        captureThread?.start()
    }

    @Synchronized
    private fun stopCapture() {
        if (!running && record == null) return
        running = false
        try {
            captureThread?.join(400)
        } catch (_: Throwable) {
        }
        captureThread = null
        val r = record
        record = null
        try {
            if (r != null) {
                if (r.recordingState == AudioRecord.RECORDSTATE_RECORDING) r.stop()
                r.release()
            }
        } catch (_: Throwable) {
        }
    }
}
