package com.parsgrand.voiceaccept

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.provider.Settings
import android.view.WindowManager

/**
 * Floating mic bubble (SYSTEM_ALERT_WINDOW overlay) + foreground service.
 * Used for the "always visible" bubble mode and manual start (Quick Settings
 * tile / Settings button). When the setting «ظاهر شدن خودکار هنگام باز شدن
 * کیبورد» is active, [KeyboardAccessibilityService] shows the same bubble
 * directly as an accessibility overlay while any keyboard is open.
 */
class FloatingBubbleService : Service() {

    companion object {
        const val ACTION_START = "com.parsgrand.voiceaccept.OVERLAY_START"
        const val ACTION_STOP = "com.parsgrand.voiceaccept.OVERLAY_STOP"
        const val ACTION_SHOW = "com.parsgrand.voiceaccept.OVERLAY_SHOW"
        const val ACTION_HIDE = "com.parsgrand.voiceaccept.OVERLAY_HIDE"
        const val ACTION_TOGGLE_RECORD = "com.parsgrand.voiceaccept.OVERLAY_TOGGLE_RECORD"
        private const val CHANNEL_ID = "voiceaccept_bubble"
        private const val NOTIF_ID = 4201

        @Volatile
        var isRunning: Boolean = false
            private set

        /**
         * Starts the floating bubble from a foreground context (activity / tile
         * trampoline). Returns true when the service start was accepted.
         */
        fun startFromForeground(context: Context): Boolean {
            return try {
                val intent = Intent(context, FloatingBubbleService::class.java)
                    .setAction(ACTION_START)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
                true
            } catch (_: Throwable) {
                false
            }
        }

        /** Starts or stops dictation on the always-visible bubble (volume-button quick record). */
        fun requestToggle(context: Context) {
            try {
                val intent = Intent(context, FloatingBubbleService::class.java)
                if (isRunning) {
                    intent.action = ACTION_TOGGLE_RECORD
                    context.startService(intent)
                } else {
                    if (!Settings.canDrawOverlays(context)) return
                    intent.action = ACTION_START
                    intent.putExtra("toggle_record", true)
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        context.startForegroundService(intent)
                    } else {
                        context.startService(intent)
                    }
                }
            } catch (_: Throwable) {
            }
        }
    }

    private var overlay: BubbleOverlay? = null
    private var foregroundStarted = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        DictationConfig.load(this)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val action = intent?.action ?: ACTION_START
        if (action == ACTION_STOP) {
            stopSelf()
            return START_NOT_STICKY
        }
        when (action) {
            ACTION_HIDE -> {
                overlay?.hide()
                if (DictationConfig.bubbleMode != "always") {
                    stopSelf()
                    return START_NOT_STICKY
                }
                return START_STICKY
            }
            ACTION_SHOW -> {
                if (!startAsForeground("VoiceAccept — برای دیکته روی حباب بزنید")) return START_NOT_STICKY
                ensureOverlay()?.show()
                isRunning = true
                DictationTileService.requestUpdate(this)
                return START_STICKY
            }
            ACTION_TOGGLE_RECORD -> {
                if (!startAsForeground("VoiceAccept — در حال دیکته")) return START_NOT_STICKY
                val o = ensureOverlay()
                o.autoCloseAfterFinal = DictationConfig.bubbleMode != "always" && !isRunning
                o.show()
                isRunning = true
                o.toggleRecording()
                DictationTileService.requestUpdate(this)
                return START_STICKY
            }
            else -> {
                if (!startAsForeground("VoiceAccept — برای دیکته روی حباب بزنید")) return START_NOT_STICKY
                if (!isRunning) {
                    if (!Settings.canDrawOverlays(this)) {
                        Notifications.showToast(this, "برای نمایش حباب، اجازهٔ «نمایش روی برنامه‌های دیگر» را به VoiceAccept بدهید")
                        stopSelf()
                        return START_NOT_STICKY
                    }
                    ensureOverlay()?.show()
                    isRunning = true
                    if (intent?.getBooleanExtra("toggle_record", false) == true) {
                        ensureOverlay()?.toggleRecording()
                    }
                    DictationTileService.requestUpdate(this)
                }
                return START_STICKY
            }
        }
    }

    private fun ensureOverlay(): BubbleOverlay {
        val existing = overlay
        if (existing != null) return existing
        val wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager
        val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }
        val o = BubbleOverlay(
            context = this,
            windowManager = wm,
            layoutType = type,
            onClose = {
                stopSelf()
            },
        )
        overlay = o
        return o
    }

    private fun startAsForeground(text: String): Boolean {
        try {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val channel = NotificationChannel(CHANNEL_ID, "حباب شناور دیکته", NotificationManager.IMPORTANCE_LOW)
                channel.description = "سرویس حباب میکروفن VoiceAccept"
                nm.createNotificationChannel(channel)
            }
            val openApp = PendingIntent.getActivity(
                this, 0,
                Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val stopIntent = PendingIntent.getService(
                this, 1,
                Intent(this, FloatingBubbleService::class.java).setAction(ACTION_STOP),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(this, CHANNEL_ID)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(this)
            }
            val notification = builder
                .setSmallIcon(android.R.drawable.ic_btn_speak_now)
                .setContentTitle("VoiceAccept")
                .setContentText(text)
                .setContentIntent(openApp)
                .addAction(Notification.Action.Builder(null, "بستن", stopIntent).build())
                .setOngoing(true)
                .build()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                try {
                    startForeground(NOTIF_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
                } catch (_: SecurityException) {
                    // RECORD_AUDIO missing or background start: use the safe
                    // specialUse type instead of crashing the service.
                    startForegroundWithFallback(notification)
                } catch (_: Throwable) {
                    startForegroundWithFallback(notification)
                }
            } else {
                startForeground(NOTIF_ID, notification)
            }
            foregroundStarted = true
            return true
        } catch (t: Throwable) {
            // Android 14+ may refuse a background microphone FGS start; fall back
            // to a plain foreground notification without the microphone type.
            try {
                val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    Notification.Builder(this, CHANNEL_ID)
                } else {
                    @Suppress("DEPRECATION")
                    Notification.Builder(this)
                }
                val n = builder
                    .setSmallIcon(android.R.drawable.ic_btn_speak_now)
                    .setContentTitle("VoiceAccept")
                    .setContentText(text)
                    .setOngoing(true)
                    .build()
                startForegroundWithFallback(n)
                foregroundStarted = true
                return true
            } catch (_: Throwable) {
                return false
            }
        }
    }

    private fun startForegroundWithFallback(n: Notification) {
        if (Build.VERSION.SDK_INT >= 34) {
            try {
                startForeground(NOTIF_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
                return
            } catch (_: Throwable) {
            }
        }
        try {
            startForeground(NOTIF_ID, n)
        } catch (_: Throwable) {
        }
    }

    override fun onDestroy() {
        isRunning = false
        try {
            overlay?.release()
        } catch (_: Throwable) {
        }
        overlay = null
        DictationTileService.requestUpdate(this)
        super.onDestroy()
    }
}
