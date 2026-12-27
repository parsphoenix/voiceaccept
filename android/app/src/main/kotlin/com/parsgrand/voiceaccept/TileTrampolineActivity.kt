package com.parsgrand.voiceaccept

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings

/**
 * Invisible/translucent trampoline activity opened by the Quick Settings tile.
 *
 * Why: on Android 14–17 (HyperOS included) an app cannot start a microphone
 * foreground service from the background; a tile click is not a foreground
 * context. While this activity is briefly in the foreground, starting
 * FloatingBubbleService (foregroundServiceType=microphone) is allowed.
 */
class TileTrampolineActivity : Activity() {

    companion object {
        const val EXTRA_NEED_OVERLAY = "need_overlay"
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        try {
            handle()
        } catch (_: Throwable) {
        }
        finish()
        overridePendingTransition(0, 0)
    }

    private fun handle() {
        val haveOverlay = Settings.canDrawOverlays(this)
        if (!haveOverlay) {
            TileLaunchPrefs.setPendingStart(this, true)
            Notifications.showToast(this, "برای نمایش حباب، اجازهٔ «نمایش روی برنامه‌های دیگر» را به VoiceAccept بدهید")
            openOverlayPermissionOrApp()
            return
        }
        if (FloatingBubbleService.isRunning) return

        // Microphone permission missing: open the app so MainActivity can ask.
        val micGranted = checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED
        if (!micGranted) {
            Notifications.showToast(this, "برای دیکته، اجازهٔ میکروفون را در VoiceAccept فعال کنید")
        }

        if (Build.VERSION.SDK_INT >= 33 && !Notifications.allowed(this)) {
            Notifications.showToast(this, "اعلان‌های VoiceAccept خاموش است؛ اعلان سرویس حباب نمایش داده نمی‌شود")
        }

        val started = FloatingBubbleService.startFromForeground(this)
        if (!started) {
            Notifications.showToast(this, "باز کردن حباب شناور ناموفق بود؛ VoiceAccept را باز کنید و دوباره تلاش کنید")
            openApp()
            return
        }
        DictationTileService.requestUpdate(this)
    }

    private fun openOverlayPermissionOrApp() {
        try {
            startActivity(
                Intent(
                    Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                    Uri.parse("package:$packageName"),
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            )
            return
        } catch (_: Throwable) {
        }
        openApp()
    }

    private fun openApp() {
        try {
            startActivity(
                Intent(this, MainActivity::class.java).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                    putExtra("open_overlay_settings", !Settings.canDrawOverlays(this@TileTrampolineActivity))
                }
            )
        } catch (_: Throwable) {
        }
    }
}

/** Small SharedPreferences helper for the "tile tapped, waiting for overlay permission" flag. */
object TileLaunchPrefs {
    private const val PREFS = "voiceaccept_tile"
    private const val KEY_PENDING = "pending_start"

    fun setPendingStart(ctx: Context, pending: Boolean) {
        try {
            ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                .putBoolean(KEY_PENDING, pending).apply()
        } catch (_: Throwable) {
        }
    }

    fun isPendingStart(ctx: Context): Boolean {
        return try {
            ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean(KEY_PENDING, false)
        } catch (_: Throwable) {
            false
        }
    }
}

/** Notification permission + toast helpers shared by the tile / trampoline / service. */
object Notifications {
    fun allowed(ctx: Context): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= 33) {
                ctx.checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) ==
                    PackageManager.PERMISSION_GRANTED
            } else {
                val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as android.app.NotificationManager
                nm.areNotificationsEnabled()
            }
        } catch (_: Throwable) {
            true
        }
    }

    fun showToast(ctx: Context, message: String) {
        try {
            android.widget.Toast.makeText(ctx.applicationContext, message, android.widget.Toast.LENGTH_LONG).show()
        } catch (_: Throwable) {
        }
    }
}
