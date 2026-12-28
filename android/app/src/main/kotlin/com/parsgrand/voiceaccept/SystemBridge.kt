package com.parsgrand.voiceaccept

import android.Manifest
import android.app.Activity
import android.app.ActivityManager
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaPlayer
import android.net.Uri
import android.os.Build
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.CalendarContract
import android.provider.OpenableColumns
import android.provider.Settings
import android.view.inputmethod.InputMethodManager
import android.widget.Toast
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.TimeZone
import java.util.concurrent.Executors

/**
 * System integration bridge: permissions, settings deep links, SAF file picker,
 * audio decoding, overlay service, IME sync and device/RAM info.
 */
class SystemBridge(private val activity: MainActivity) : MethodChannel.MethodCallHandler {

    companion object {
        const val REQ_PERMISSIONS = 1002
        const val REQ_PICK_FILE = 1003
    }

    private val io = Executors.newSingleThreadExecutor { r ->
        Thread(r, "voiceaccept-io").apply { isDaemon = true }
    }
    private val main = Handler(Looper.getMainLooper())
    private var pendingPermissionName: String? = null
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var pendingPickResult: MethodChannel.Result? = null

    private var player: MediaPlayer? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getStatus" -> result.success(statusMap())
            "requestPermission" -> requestPermission(call.argument<String>("name") ?: "", result)
            "openSettings" -> result.success(openSettings(call.argument<String>("target") ?: "app"))
            "pickFile" -> pickFile(call.argument<String>("kind") ?: "audio", result)
            "shareText" -> result.success(shareText(call.argument<String>("text") ?: ""))
            "shareFile" -> result.success(
                shareFile(
                    call.argument<String>("path") ?: "",
                    call.argument<String>("mimeType") ?: ""
                )
            )
            "startOverlay" -> result.success(startOverlay())
            "stopOverlay" -> {
                try {
                    activity.stopService(Intent(activity, FloatingBubbleService::class.java))
                } catch (_: Throwable) {
                }
                result.success(true)
            }
            "audioPlay" -> result.success(playAudio(call.argument<String>("path") ?: ""))
            "audioStop" -> {
                stopAudio()
                result.success(true)
            }
            "audioSeek" -> {
                val pos = call.argument<Number>("positionMs")?.toInt() ?: 0
                val mp = player
                if (mp != null) {
                    try {
                        mp.seekTo(pos.coerceAtLeast(0))
                        result.success(mp.currentPosition)
                    } catch (_: Throwable) {
                        result.success(-1)
                    }
                } else {
                    result.success(-1)
                }
            }
            "audioPosition" -> {
                val mp = player
                result.success(if (mp == null) -1 else try { mp.currentPosition } catch (_: Throwable) { -1 })
            }
            "syncConfig" -> {
                val args = call.arguments as? Map<*, *>
                val values = HashMap<String, Any?>()
                if (args != null) {
                    for ((k, v) in args) values[k.toString()] = v
                }
                DictationConfig.save(activity, values)
                result.success(null)
            }
            "decodeAudioFile" -> decodeAudioFile(call.argument<String>("path") ?: "", result)
            "getSharedAudio" -> result.success(SharedAudioInbox.consume())
            "addCalendarEvent" -> result.success(
                addCalendarEvent(
                    title = call.argument<String>("title") ?: "",
                    notes = call.argument<String>("notes") ?: "",
                    beginMs = call.argument<Number>("beginMs")?.toLong(),
                    endMs = call.argument<Number>("endMs")?.toLong(),
                    allDay = call.argument<Boolean>("allDay") == true,
                )
            )
            "getAppDocumentsDir" -> {
                val dir = activity.getExternalFilesDir(null) ?: activity.filesDir
                result.success(dir.absolutePath)
            }
            // v2.0.1 in-app auto-update: hand a verified APK to the system
            // package installer (FileProvider content:// URI + ACTION_VIEW).
            // Android always shows its own confirm dialog — a sideloaded app
            // cannot bypass it without root/privileged permissions.
            "installApk" -> result.success(installApk(call.argument<String>("path") ?: ""))
            else -> result.notImplemented()
        }
    }

    private fun isGranted(permission: String): Boolean =
        activity.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    /**
     * v1.6.0 «افزودن به تقویم»: opens the system calendar's insert screen via
     * the standard ACTION_INSERT intent — no calendar permission is required
     * because the user confirms the event in their own calendar app.
     */
    private fun addCalendarEvent(title: String, notes: String, beginMs: Long?, endMs: Long?, allDay: Boolean): Boolean {
        val t = title.trim().ifEmpty { "یادآوری VoiceAccept" }
        return try {
            val begin = beginMs ?: System.currentTimeMillis()
            val end = endMs ?: (begin + 60 * 60 * 1000L)
            val intent = Intent(Intent.ACTION_INSERT).apply {
                data = CalendarContract.Events.CONTENT_URI
                putExtra(CalendarContract.Events.TITLE, t)
                if (notes.trim().isNotEmpty()) putExtra(CalendarContract.Events.DESCRIPTION, notes.trim())
                putExtra(CalendarContract.EXTRA_EVENT_BEGIN_TIME, begin)
                putExtra(CalendarContract.EXTRA_EVENT_END_TIME, end)
                putExtra(CalendarContract.Events.ALL_DAY, allDay)
                putExtra(CalendarContract.Events.EVENT_TIMEZONE, TimeZone.getDefault().id)
            }
            activity.startActivity(intent)
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun statusMap(): Map<String, Any> {
        val imm = activity.getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager
        val enabledMethods = try {
            imm.enabledInputMethodList
        } catch (_: Throwable) {
            emptyList()
        }
        val imeEnabled = enabledMethods.any {
            it.packageName == activity.packageName && it.serviceName.contains("VoiceImeService")
        }
        val defaultIme = Settings.Secure.getString(
            activity.contentResolver, Settings.Secure.DEFAULT_INPUT_METHOD
        ) ?: ""
        val imeSelected = defaultIme.contains("VoiceImeService")
        val notifGranted = if (Build.VERSION.SDK_INT >= 33) {
            isGranted(Manifest.permission.POST_NOTIFICATIONS)
        } else {
            (activity.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).areNotificationsEnabled()
        }
        val power = activity.getSystemService(Context.POWER_SERVICE) as PowerManager
        val am = activity.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val mi = ActivityManager.MemoryInfo()
        am.getMemoryInfo(mi)
        return mapOf(
            "microphone" to isGranted(Manifest.permission.RECORD_AUDIO),
            "notifications" to notifGranted,
            "overlay" to Settings.canDrawOverlays(activity),
            "overlayRunning" to FloatingBubbleService.isRunning,
            "imeEnabled" to imeEnabled,
            "imeSelected" to imeSelected,
            "batteryOptimized" to power.isIgnoringBatteryOptimizations(activity.packageName),
            "availableRamMb" to (mi.availMem / 1048576L).toInt(),
            "totalRamMb" to (mi.totalMem / 1048576L).toInt(),
            "deviceModel" to "${Build.MANUFACTURER} ${Build.MODEL}".trim(),
            "abi" to (Build.SUPPORTED_ABIS.firstOrNull() ?: ""),
            "cores" to Runtime.getRuntime().availableProcessors(),
            "sdkInt" to Build.VERSION.SDK_INT,
            "defaultIme" to defaultIme,
            "accessibility" to (KeyboardAccessibilityService.isEnabledIn(activity) && KeyboardAccessibilityService.isConnected),
            "accessibilityEnabled" to KeyboardAccessibilityService.isEnabledIn(activity),
            "bubbleMode" to DictationConfig.bubbleMode,
            "volumeButtonToggle" to DictationConfig.volumeButtonToggle,
        )
    }

    private fun requestPermission(name: String, result: MethodChannel.Result) {
        if (pendingPermissionResult != null) {
            result.success(false)
            return
        }
        when (name) {
            "microphone" -> {
                if (isGranted(Manifest.permission.RECORD_AUDIO)) {
                    result.success(true)
                    return
                }
                pendingPermissionName = name
                pendingPermissionResult = result
                activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), REQ_PERMISSIONS)
            }
            "notifications" -> {
                if (Build.VERSION.SDK_INT >= 33 && !isGranted(Manifest.permission.POST_NOTIFICATIONS)) {
                    pendingPermissionName = name
                    pendingPermissionResult = result
                    activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQ_PERMISSIONS)
                } else {
                    result.success(
                        if (Build.VERSION.SDK_INT >= 33) isGranted(Manifest.permission.POST_NOTIFICATIONS)
                        else (activity.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).areNotificationsEnabled()
                    )
                }
            }
            else -> result.success(false)
        }
    }

    fun onPermissionResult(requestCode: Int, grantResults: IntArray) {
        if (requestCode != REQ_PERMISSIONS) return
        val name = pendingPermissionName
        val pending = pendingPermissionResult
        pendingPermissionName = null
        pendingPermissionResult = null
        if (pending == null) return
        val granted = when (name) {
            "microphone" -> isGranted(Manifest.permission.RECORD_AUDIO)
            "notifications" -> if (Build.VERSION.SDK_INT >= 33) isGranted(Manifest.permission.POST_NOTIFICATIONS)
            else grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            else -> false
        }
        main.post { pending.success(granted) }
    }

    private fun openSettings(target: String): Boolean {
        return try {
            val intent: Intent = when (target) {
                "overlay" -> Intent(
                    Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                    Uri.parse("package:${activity.packageName}")
                )
                "ime" -> Intent(Settings.ACTION_INPUT_METHOD_SETTINGS)
                "accessibility" -> Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
                "imePicker" -> {
                    val imm = activity.getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager
                    imm.showInputMethodPicker()
                    return true
                }
                "battery" -> Intent(
                    Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                    Uri.parse("package:${activity.packageName}")
                )
                "notification" -> Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                    putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName)
                }
                "quickTile" -> {
                    Toast.makeText(
                        activity,
                        "نوار وضعیت را پایین بکشید، روی ویرایش (✎) بزنید و کاشی VoiceAccept را اضافه کنید",
                        Toast.LENGTH_LONG
                    ).show()
                    return true
                }
                else -> Intent(
                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.parse("package:${activity.packageName}")
                )
            }
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            activity.startActivity(intent)
            true
        } catch (t: Throwable) {
            try {
                if (target == "battery") {
                    val fallback = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
                    fallback.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    activity.startActivity(fallback)
                    return true
                }
            } catch (_: Throwable) {
            }
            false
        }
    }

    private fun pickFile(kind: String, result: MethodChannel.Result) {
        if (pendingPickResult != null) {
            result.success(null)
            return
        }
        pendingPickResult = result
        try {
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                if (kind == "audio") {
                    type = "*/*"
                    putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("audio/*", "video/mp4", "application/ogg"))
                } else {
                    type = "*/*"
                }
            }
            activity.startActivityForResult(intent, REQ_PICK_FILE)
        } catch (t: Throwable) {
            pendingPickResult = null
            result.success(null)
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != REQ_PICK_FILE) return
        val pending = pendingPickResult
        pendingPickResult = null
        if (pending == null) return
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            main.post { pending.success(null) }
            return
        }
        io.execute {
            try {
                var name = "audio_${System.currentTimeMillis()}"
                var size = 0L
                try {
                    activity.contentResolver.query(uri, null, null, null, null)?.use { cursor ->
                        if (cursor.moveToFirst()) {
                            val nameIdx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                            val sizeIdx = cursor.getColumnIndex(OpenableColumns.SIZE)
                            if (nameIdx >= 0) {
                                val n = cursor.getString(nameIdx)
                                if (!n.isNullOrBlank()) name = n
                            }
                            if (sizeIdx >= 0) size = cursor.getLong(sizeIdx)
                        }
                    }
                } catch (_: Throwable) {
                }
                val safe = name.replace(Regex("[^A-Za-z0-9._\\-\\u0600-\\u06FF]"), "_")
                val dir = File(activity.cacheDir, "picked").apply { mkdirs() }
                val out = File(dir, safe)
                activity.contentResolver.openInputStream(uri)?.use { input ->
                    out.outputStream().use { output -> input.copyTo(output) }
                }
                val response = mapOf(
                    "path" to out.absolutePath,
                    "name" to name,
                    "size" to out.length(),
                )
                main.post { pending.success(response) }
            } catch (t: Throwable) {
                main.post { pending.error("pick_failed", t.message ?: "File copy failed", null) }
            }
        }
    }

    /** v2.0.1: opens the system installer for a downloaded, verified APK. */
    private fun installApk(path: String): Map<String, Any?> {
        val f = File(path)
        if (!f.exists() || !f.isFile) {
            return mapOf(
                "ok" to false,
                "message" to "فایل APK به‌روزرسانی پیدا نشد",
                "detail" to path,
            )
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !activity.packageManager.canRequestPackageInstalls()
        ) {
            try {
                val settings = Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:" + activity.packageName)
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                activity.startActivity(settings)
            } catch (_: Throwable) {
            }
            return mapOf(
                "ok" to false,
                "message" to "اجازهٔ «نصب برنامه‌های ناشناس» برای VoiceAccept روشن نیست؛ در صفحهٔ تنظیمات بازشده آن را فعال کنید و دوباره «اجرای به‌روزرسانی» را بزنید.",
                "needsPermission" to true,
            )
        }
        return try {
            val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.fileprovider", f)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            activity.startActivity(intent)
            mapOf(
                "ok" to true,
                "message" to "صفحهٔ نصب اندروید باز شد؛ برای به‌روزرسانی روی «نصب» بزنید (اندروید همیشه این تأیید را نشان می‌دهد).",
            )
        } catch (t: Throwable) {
            mapOf(
                "ok" to false,
                "message" to (t.message ?: "باز کردن نصب‌کنندهٔ اندروید ناموفق بود"),
                "detail" to t.javaClass.simpleName,
            )
        }
    }

    private fun shareText(text: String): Boolean {
        return try {
            if (text.isEmpty()) return false
            val send = Intent(Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(Intent.EXTRA_TEXT, text)
            }
            activity.startActivity(Intent.createChooser(send, "اشتراک‌گذاری متن"))
            true
        } catch (_: Throwable) {
            false
        }
    }

    /** Shares an exported document with a content:// URI via FileProvider. */
    private fun shareFile(path: String, mimeType: String): Boolean {
        return try {
            val f = File(path)
            if (!f.exists() || !f.isFile) return false
            val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.fileprovider", f)
            var type = mimeType.trim()
            if (type.isEmpty()) {
                val ext = f.extension.lowercase()
                type = MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: when (ext) {
                    "docx" -> "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
                    "pdf" -> "application/pdf"
                    else -> "application/octet-stream"
                }
            }
            val send = Intent(Intent.ACTION_SEND).apply {
                this.type = type
                putExtra(Intent.EXTRA_STREAM, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            activity.startActivity(Intent.createChooser(send, "اشتراک‌گذاری فایل"))
            true
        } catch (_: Throwable) {
            false
        }
    }

    fun release() {
        stopAudio()
    }

    private fun playAudio(path: String): Int {
        stopAudio()
        return try {
            val f = File(path)
            if (!f.exists()) return -1
            val mp = MediaPlayer()
            mp.setDataSource(f.absolutePath)
            mp.prepare()
            mp.start()
            player = mp
            mp.duration
        } catch (t: Throwable) {
            -1
        }
    }

    private fun stopAudio() {
        try {
            player?.stop()
        } catch (_: Throwable) {
        }
        try {
            player?.release()
        } catch (_: Throwable) {
        }
        player = null
    }

    private fun startOverlay(): Boolean {
        if (!Settings.canDrawOverlays(activity)) return false
        return try {
            val intent = Intent(activity, FloatingBubbleService::class.java)
                .setAction(FloatingBubbleService.ACTION_START)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                activity.startForegroundService(intent)
            } else {
                activity.startService(intent)
            }
            true
        } catch (t: Throwable) {
            false
        }
    }

    private fun decodeAudioFile(path: String, result: MethodChannel.Result) {
        io.execute {
            try {
                val decoded = AudioFileDecoder.decodeTo16kMono(path)
                if (decoded == null) {
                    main.post { result.error("decode_failed", "فایل صوتی قابل رمزگشایی نبود", null) }
                    return@execute
                }
                val response = mapOf(
                    "samples" to decoded.samples,
                    "sampleRate" to 16000,
                    "durationMs" to decoded.durationMs,
                    "name" to File(path).name,
                )
                main.post { result.success(response) }
            } catch (t: Throwable) {
                main.post { result.error("decode_failed", t.message ?: "Audio decode failed", null) }
            }
        }
    }
}
