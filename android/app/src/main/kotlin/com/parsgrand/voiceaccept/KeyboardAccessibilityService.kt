package com.parsgrand.voiceaccept

import android.accessibilityservice.AccessibilityService
import android.content.ComponentName
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.KeyEvent
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent

/**
 * Accessibility service that only watches **window state/type changes** to know
 * when any on-screen keyboard (any IME app) opens or closes, in order to show
 * or hide the VoiceAccept floating bubble automatically.
 *
 * Privacy: `canRetrieveWindowContent="false"` in accessibility_service_config —
 * this service NEVER reads window content, text, or input; it only inspects
 * the event type and the window class/package name.
 *
 * It also receives filtered key events when the user enables the optional
 * «فشردن طولانی دکمهٔ کم کردن صدا» quick-record toggle.
 */
class KeyboardAccessibilityService : AccessibilityService() {

    companion object {
        @Volatile
        var isConnected: Boolean = false
            private set

        private val SERVICE_CLASS = KeyboardAccessibilityService::class.java.name

        /** True when VoiceAccept's accessibility service is enabled in system settings. */
        fun isEnabledIn(context: Context): Boolean {
            return try {
                val enabled = Settings.Secure.getString(
                    context.contentResolver,
                    Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES
                ) ?: return false
                val expected = ComponentName(context.packageName, SERVICE_CLASS)
                val flat = expected.flattenToString()
                val short = expected.flattenToShortString()
                enabled.split(':').any { it.equals(flat, true) || it.equals(short, true) }
            } catch (_: Throwable) {
                false
            }
        }
    }

    private val handler = Handler(Looper.getMainLooper())
    private var bubble: BubbleOverlay? = null
    private var keyboardVisible = false
    private var pendingShow: Runnable? = null
    private var pendingHide: Runnable? = null
    private var volumeLongPressed = false
    private val volumeLongPress = Runnable {
        if (DictationConfig.volumeButtonToggle) {
            volumeLongPressed = true
            triggerQuickRecord()
        }
    }

    override fun onServiceConnected() {
        super.onServiceConnected()
        isConnected = true
        DictationConfig.load(this)
        keyboardVisible = false
    }

    override fun onInterrupt() {}

    override fun onDestroy() {
        isConnected = false
        handler.removeCallbacksAndMessages(null)
        bubble?.release()
        bubble = null
        super.onDestroy()
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (event == null) return
        DictationConfig.load(this)
        when (event.eventType) {
            AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED -> {
                val cls = event.className?.toString() ?: ""
                val pkg = event.packageName?.toString() ?: ""
                val looksLikeKeyboard = isKeyboardWindow(cls, pkg)
                if (looksLikeKeyboard) {
                    scheduleKeyboardState(true)
                } else if (keyboardVisible) {
                    // Focus returned to an application window → keyboard is gone.
                    scheduleKeyboardState(false)
                }
            }
            AccessibilityEvent.TYPE_WINDOWS_CHANGED -> {
                // Text carries the changed window types, e.g. "TYPE_INPUT_METHOD".
                val types = try {
                    event.text.joinToString("|")
                } catch (_: Throwable) {
                    ""
                }
                if (types.isNotEmpty()) {
                    if (types.contains("INPUT_METHOD")) scheduleKeyboardState(true)
                    else if (types.contains("APPLICATION")) scheduleKeyboardState(false)
                }
            }
        }
    }

    private fun isKeyboardWindow(className: String, pkg: String): Boolean {
        val c = className.lowercase()
        if (c.contains("inputmethod") || c.contains("keyboard") || c.contains("keyguard")) return true
        val imePkg = try {
            Settings.Secure.getString(contentResolver, Settings.Secure.DEFAULT_INPUT_METHOD) ?: ""
        } catch (_: Throwable) {
            ""
        }
        if (imePkg.isNotEmpty() && imePkg.startsWith(pkg) && pkg.isNotEmpty()) return true
        val enabled = try {
            Settings.Secure.getString(contentResolver, Settings.Secure.ENABLED_INPUT_METHODS) ?: ""
        } catch (_: Throwable) {
            ""
        }
        return enabled.split(':').any { it.startsWith(pkg) && pkg.isNotEmpty() }
    }

    private fun scheduleKeyboardState(visible: Boolean) {
        pendingShow?.let { handler.removeCallbacks(it) }
        pendingHide?.let { handler.removeCallbacks(it) }
        pendingShow = null
        pendingHide = null
        if (visible) {
            pendingShow = Runnable {
                pendingShow = null
                onKeyboardShown()
            }
            handler.postDelayed(pendingShow!!, 120)
        } else {
            pendingHide = Runnable {
                pendingHide = null
                onKeyboardHidden()
            }
            handler.postDelayed(pendingHide!!, 320)
        }
    }

    private fun onKeyboardShown() {
        if (keyboardVisible) return
        keyboardVisible = true
        if (DictationConfig.bubbleMode != "auto") return
        val b = ensureBubble()
        b.autoCloseAfterFinal = false
        b.show(entrance = true)
    }

    private fun onKeyboardHidden() {
        if (!keyboardVisible) return
        keyboardVisible = false
        if (DictationConfig.bubbleMode != "auto") return
        bubble?.hide()
    }

    private fun ensureBubble(): BubbleOverlay {
        val existing = bubble
        if (existing != null) return existing
        val wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager
        val o = BubbleOverlay(
            context = this,
            windowManager = wm,
            layoutType = WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            onClose = {
                bubble?.hide()
            },
        )
        bubble = o
        return o
    }

    /** Long-press volume button → start/stop dictation (experimental, device-dependent). */
    override fun onKeyEvent(event: KeyEvent): Boolean {
        if (!DictationConfig.volumeButtonToggle) return false
        val code = event.keyCode
        if (code != KeyEvent.KEYCODE_VOLUME_DOWN && code != KeyEvent.KEYCODE_VOLUME_UP) {
            return super.onKeyEvent(event)
        }
        when (event.action) {
            KeyEvent.ACTION_DOWN -> {
                if (event.repeatCount == 0) {
                    volumeLongPressed = false
                    handler.postDelayed(volumeLongPress, 550)
                }
                return volumeLongPressed
            }
            KeyEvent.ACTION_UP -> {
                handler.removeCallbacks(volumeLongPress)
                if (volumeLongPressed) {
                    volumeLongPressed = false
                    return true
                }
                return false
            }
        }
        return super.onKeyEvent(event)
    }

    private fun triggerQuickRecord() {
        if (DictationConfig.bubbleMode == "always" && FloatingBubbleService.isRunning) {
            FloatingBubbleService.requestToggle(this)
            return
        }
        val b = ensureBubble()
        b.autoCloseAfterFinal = keyboardVisible
        if (!b.isAttached) b.show(entrance = true)
        b.toggleRecording()
    }
}
