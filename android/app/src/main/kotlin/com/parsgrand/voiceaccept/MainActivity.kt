package com.parsgrand.voiceaccept

import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.provider.OpenableColumns
import android.provider.Settings
import android.webkit.MimeTypeMap
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {

    private var audioHandler: AudioCaptureHandler? = null
    private var whisperBridge: WhisperBridge? = null
    private var tinyAsrBridge: TinyAsrBridge? = null
    private var audioCppBridge: AudioCppBridge? = null
    private var systemBridge: SystemBridge? = null
    private var secureStore: SecureStore? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        DictationConfig.load(this)

        val audio = AudioCaptureHandler(applicationContext, this)
        audioHandler = audio
        MethodChannel(messenger, "com.parsgrand.voiceaccept/audio").setMethodCallHandler(audio)
        EventChannel(messenger, "com.parsgrand.voiceaccept/audio_events").setStreamHandler(audio)

        val whisper = WhisperBridge()
        whisperBridge = whisper
        MethodChannel(messenger, "com.parsgrand.voiceaccept/whisper").setMethodCallHandler(whisper)

        val tinyAsr = TinyAsrBridge(applicationContext)
        tinyAsrBridge = tinyAsr
        MethodChannel(messenger, "com.parsgrand.voiceaccept/tinyasr").setMethodCallHandler(tinyAsr)

        val audioCpp = AudioCppBridge()
        audioCppBridge = audioCpp
        MethodChannel(messenger, "com.parsgrand.voiceaccept/audiocpp").setMethodCallHandler(audioCpp)

        // Extract the bundled Silero VAD for the TinyASR native engine once.
        try {
            TinyAsrPaths.ensureVad(applicationContext)
        } catch (_: Throwable) {
        }

        val system = SystemBridge(this)
        systemBridge = system
        MethodChannel(messenger, "com.parsgrand.voiceaccept/system").setMethodCallHandler(system)

        val secure = SecureStore(applicationContext)
        secureStore = secure
        MethodChannel(messenger, "com.parsgrand.voiceaccept/secure").setMethodCallHandler(secure)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleOverlayExtra(intent)
        handleSharedAudio(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleOverlayExtra(intent)
        handleSharedAudio(intent)
    }

    /** v1.6.0 Share-to-VoiceAccept: copy a shared audio file to the app cache. */
    private fun handleSharedAudio(intent: Intent?) {
        if (intent == null) return
        val action = intent.action ?: return
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) return
        val uri: Uri = try {
            if (action == Intent.ACTION_SEND_MULTIPLE) {
                val list = intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
                list?.firstOrNull() ?: return
            } else {
                @Suppress("DEPRECATION")
                (intent.getParcelableExtra(Intent.EXTRA_STREAM) as? Uri) ?: return
            }
        } catch (_: Throwable) {
            return
        }
        Thread({
            try {
                val resolver = contentResolver
                val mime = resolver.getType(uri) ?: intent.type ?: "audio/*"
                var displayName = "shared_audio"
                try {
                    resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                        if (c.moveToFirst()) {
                            val n = c.getString(0)
                            if (!n.isNullOrBlank()) displayName = n
                        }
                    }
                } catch (_: Throwable) {
                }
                var ext = MimeTypeMap.getSingleton().getExtensionFromMimeType(mime) ?: ""
                if (ext.isEmpty()) {
                    val dot = displayName.lastIndexOf('.')
                    if (dot > 0) ext = displayName.substring(dot + 1)
                }
                if (ext.isEmpty()) ext = "dat"
                val dir = java.io.File(cacheDir, "shared_audio")
                if (!dir.exists()) dir.mkdirs()
                val out = File(dir, "shared_${System.currentTimeMillis()}.$ext")
                val input = resolver.openInputStream(uri)
                if (input != null) {
                    input.use { ins ->
                        out.outputStream().use { os -> ins.copyTo(os) }
                    }
                    SharedAudioInbox.put(out.absolutePath, displayName, mime)
                }
            } catch (_: Throwable) {
            }
        }, "voiceaccept-share-copy").start()
    }

    override fun onResume() {
        super.onResume()
        // Quick Settings tile tapped earlier while the overlay permission was
        // missing: once the user granted it and came back, show the bubble.
        try {
            if (TileLaunchPrefs.isPendingStart(this) && Settings.canDrawOverlays(this)) {
                TileLaunchPrefs.setPendingStart(this, false)
                if (!FloatingBubbleService.isRunning) {
                    FloatingBubbleService.startFromForeground(this)
                }
                DictationTileService.requestUpdate(this)
            }
        } catch (_: Throwable) {
        }
    }

    private fun handleOverlayExtra(intent: Intent?) {
        if (intent?.getBooleanExtra("open_overlay_settings", false) == true &&
            !Settings.canDrawOverlays(this)
        ) {
            try {
                startActivity(
                    Intent(
                        Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                        Uri.parse("package:$packageName")
                    ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                )
            } catch (_: Throwable) {
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
        audioHandler?.onPermissionResult(requestCode, granted)
        systemBridge?.onPermissionResult(requestCode, grantResults)
    }

    @Deprecated("Deprecated in Activity, still used for SAF file picker results")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        systemBridge?.onActivityResult(requestCode, resultCode, data)
    }

    override fun onDestroy() {
        try {
            audioHandler?.release()
        } catch (_: Throwable) {
        }
        try {
            whisperBridge?.shutdown()
        } catch (_: Throwable) {
        }
        try {
            tinyAsrBridge?.shutdown()
        } catch (_: Throwable) {
        }
        try {
            audioCppBridge?.shutdown()
        } catch (_: Throwable) {
        }
        try {
            systemBridge?.release()
        } catch (_: Throwable) {
        }
        try {
            secureStore?.shutdown()
        } catch (_: Throwable) {
        }
        super.onDestroy()
    }
}
