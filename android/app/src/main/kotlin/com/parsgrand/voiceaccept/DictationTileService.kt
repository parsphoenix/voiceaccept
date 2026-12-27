package com.parsgrand.voiceaccept

import android.app.PendingIntent
import android.content.ComponentName
import android.content.Intent
import android.graphics.drawable.Icon
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService

/**
 * Quick Settings tile «VoiceAccept» — shows / hides the floating dictation
 * bubble from the Android shade (v1.5.0).
 *
 * Android 14+ notes:
 *  - `startActivityAndCollapse(Intent)` is deprecated/removed on API 34; the
 *    PendingIntent overload is used there.
 *  - A tile tap runs outside any activity, so starting a microphone foreground
 *    service directly can be refused with ForegroundServiceStartNotAllowedException
 *    on Android 14–17 / HyperOS. The tap therefore opens the small translucent
 *    [TileTrampolineActivity] via startActivityAndCollapse(PendingIntent); while
 *    that activity is in the foreground it starts FloatingBubbleService cleanly.
 *  - When the overlay permission (SYSTEM_ALERT_WINDOW) is not granted, the tile
 *    opens the overlay-permission screen through MainActivity instead and shows
 *    a Persian notice.
 */
class DictationTileService : TileService() {

    override fun onStartListening() {
        super.onStartListening()
        updateTile()
    }

    override fun onClick() {
        super.onClick()
        if (FloatingBubbleService.isRunning) {
            try {
                stopService(Intent(this, FloatingBubbleService::class.java))
            } catch (_: Throwable) {
            }
            updateTile()
            // Refresh again shortly after the service's onDestroy has run.
            Handler(Looper.getMainLooper()).postDelayed({ safeUpdateTile() }, 400)
            return
        }

        if (!Settings.canDrawOverlays(this)) {
            // Remember the tap: once the user grants the overlay permission and
            // returns to the app, MainActivity.onResume starts the bubble.
            TileLaunchPrefs.setPendingStart(this, true)
            val trampoline = Intent(this, TileTrampolineActivity::class.java).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                putExtra(TileTrampolineActivity.EXTRA_NEED_OVERLAY, true)
            }
            launchFromTile(trampoline)
            updateTile()
            return
        }

        if (Build.VERSION.SDK_INT >= 33 && !Notifications.allowed(this)) {
            // Notifications are off: the bubble still appears, but Android hides
            // its foreground-service notification. Tell the user in Persian.
            Notifications.showToast(this, "اجازهٔ اعلان VoiceAccept خاموش است؛ برای دیده‌شدن وضعیت دیکته آن را فعال کنید")
        }

        val trampoline = Intent(this, TileTrampolineActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        }
        launchFromTile(trampoline)
        // Tile state refreshes once the service is up.
        Handler(Looper.getMainLooper()).postDelayed({ safeUpdateTile() }, 500)
    }

    private fun launchFromTile(intent: Intent) {
        try {
            if (Build.VERSION.SDK_INT >= 34) {
                val pi = PendingIntent.getActivity(
                    this,
                    42,
                    intent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
                startActivityAndCollapse(pi)
            } else {
                @Suppress("DEPRECATION")
                startActivityAndCollapse(intent)
            }
        } catch (_: Throwable) {
            // Some OEM shades reject the collapse call; fall back to a plain
            // activity start.
            try {
                startActivity(intent)
            } catch (_: Throwable) {
            }
        }
    }

    private fun safeUpdateTile() {
        try {
            updateTile()
        } catch (_: Throwable) {
        }
    }

    private fun updateTile() {
        val tile: Tile = qsTile ?: return
        val running = FloatingBubbleService.isRunning
        tile.state = if (running) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        tile.label = "VoiceAccept"
        tile.subtitle = if (running) "حباب روشن است" else "حباب خاموش"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            try {
                tile.icon = Icon.createWithResource(this, android.R.drawable.ic_btn_speak_now)
            } catch (_: Throwable) {
            }
        }
        tile.updateTile()
    }

    companion object {
        /** Asks the system to re-run onStartListening so the tile matches state. */
        fun requestUpdate(context: android.content.Context) {
            try {
                requestListeningState(
                    context,
                    ComponentName(context, DictationTileService::class.java),
                )
            } catch (_: Throwable) {
            }
        }
    }
}
