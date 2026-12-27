package com.parsgrand.voiceaccept

import java.lang.ref.WeakReference

/**
 * v1.7.0 — in-process bridge between the floating bubble and the VoiceAccept
 * keyboard (VoiceImeService). NO AccessibilityService is involved: the bridge
 * only works while the user has selected the VoiceAccept keyboard, and then it
 * can commit text straight into the focused text box via the IME's own
 * InputConnection.
 *
 * Routing (mirrored in Dart by `lib/system_integration/ime_bridge_router.dart`):
 *  - VoiceAccept IME active → direct commit (`commitText`) + «درج شد» badge;
 *    partial text may stream as composing text and is replaced by the final
 *    commit (or cleared on cancel/error) so no word is duplicated.
 *  - Any other keyboard (Gboard, …) or failed commit → clipboard fallback
 *    («کپی شد») + tappable hint that opens the system IME picker.
 */
object ImeBridge {

    interface Host {
        /** True when the VoiceAccept keyboard is showing withInputConnection ready. */
        fun isImeActive(): Boolean
        fun commitText(text: String): Boolean
        fun setComposingText(text: String): Boolean
        fun clearComposing(): Boolean
    }

    enum class Route { DIRECT_COMMIT, CLIPBOARD }

    data class Decision(
        val route: Route,
        val badge: String,
        val hint: String?,
        val showCard: Boolean,
        val copyToClipboard: Boolean,
        val commitViaIme: Boolean,
        val offerImePicker: Boolean,
        val streamComposing: Boolean = false,
    )

    const val BADGE_INSERTED = "درج شد"
    const val BADGE_COPIED = "کپی شد"
    const val CLIPBOARD_HINT = "برای درج خودکار، کیبورد VoiceAccept را انتخاب کنید"
    const val LISTENING_LABEL = "گوش می‌دهم…"

    private val HIDDEN = Decision(
        route = Route.CLIPBOARD,
        badge = "",
        hint = null,
        showCard = false,
        copyToClipboard = false,
        commitViaIme = false,
        offerImePicker = false,
    )

    @Volatile
    private var host: WeakReference<Host>? = null

    fun register(h: Host) {
        host = WeakReference(h)
    }

    fun unregister(h: Host) {
        val current = host?.get()
        if (current == null || current === h) host = null
    }

    fun isImeActive(): Boolean = try {
        host?.get()?.isImeActive() == true
    } catch (_: Throwable) {
        false
    }

    /** Streams live partial text into the focused field as composing text. */
    fun setComposingText(text: String): Boolean = try {
        host?.get()?.setComposingText(text) == true
    } catch (_: Throwable) {
        false
    }

    /** Commits the final text; replaces any composing text cleanly. */
    fun commitText(text: String): Boolean = try {
        host?.get()?.commitText(text) == true
    } catch (_: Throwable) {
        false
    }

    fun clearComposing(): Boolean = try {
        host?.get()?.clearComposing() == true
    } catch (_: Throwable) {
        false
    }

    /** Pure routing rule for the finalized transcript. */
    fun routeFinal(imeActive: Boolean, commitSucceeded: Boolean, text: String): Decision {
        if (text.isBlank()) return HIDDEN
        return if (imeActive && commitSucceeded) {
            Decision(
                route = Route.DIRECT_COMMIT,
                badge = BADGE_INSERTED,
                hint = null,
                showCard = true,
                copyToClipboard = false,
                commitViaIme = true,
                offerImePicker = false,
            )
        } else {
            Decision(
                route = Route.CLIPBOARD,
                badge = BADGE_COPIED,
                hint = CLIPBOARD_HINT,
                showCard = true,
                copyToClipboard = true,
                commitViaIme = false,
                offerImePicker = true,
            )
        }
    }

    /** Pure routing rule for live partial text. */
    fun routePartial(imeActive: Boolean, text: String): Decision {
        if (text.isBlank()) return HIDDEN
        return Decision(
            route = if (imeActive) Route.DIRECT_COMMIT else Route.CLIPBOARD,
            badge = LISTENING_LABEL,
            hint = null,
            showCard = true,
            copyToClipboard = false,
            commitViaIme = false,
            offerImePicker = false,
            streamComposing = imeActive,
        )
    }

    /** Compact `m:ss` timer for the listening capsule. */
    fun formatTimer(elapsedMs: Long): String {
        val total = (if (elapsedMs < 0) 0L else elapsedMs) / 1000L
        val m = total / 60L
        val s = total % 60L
        return String.format(java.util.Locale.US, "%d:%02d", m, s)
    }
}
