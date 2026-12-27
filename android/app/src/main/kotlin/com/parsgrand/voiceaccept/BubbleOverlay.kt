package com.parsgrand.voiceaccept

import android.animation.ValueAnimator
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.Settings
import android.text.TextUtils
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.view.animation.DecelerateInterpolator
import android.view.animation.OvershootInterpolator
import android.view.inputmethod.InputMethodManager
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import kotlin.math.abs
import kotlin.math.max

/**
 * v1.7.0 — Concept 1 floating bubble (Wispr Flow frosted pill), in BOTH Light
 * and Dark themes (follows the app's theme mode + system dark setting):
 *
 *  - **State 1 — Idle Pill:** sleek compact frosted squircle-pill (white
 *    translucent with a soft border/shadow in Light; smoked `#141C24`
 *    translucent with a subtle 1px luminous border in Dark) showing the clean
 *    blue-green 4-bar VoiceAccept logo mark. Tap = start dictation; drag = move
 *    (snaps to the nearest screen edge on release).
 *  - **State 2 — Listening Capsule:** smooth expand into a compact frosted
 *    glass capsule: logo mark · live glowing sky→emerald waveform reacting to
 *    the real mic RMS · circular pause/resume button · compact timer `0:04` ·
 *    soft outer pulsing halo.
 *  - **State 3 — Live Text / Ready Card:** floating glass card above the
 *    keyboard with the transcript (RTL-friendly), close (×), insert/check (✓),
 *    a status badge («درج شد» / «کپی شد») and — when another keyboard is
 *    active — a tappable hint that opens the system input-method picker.
 *
 * Direct insertion uses the in-process [ImeBridge] to the VoiceAccept keyboard
 * (no AccessibilityService); otherwise the text is copied to the clipboard.
 */
class BubbleOverlay(
    private val context: Context,
    private val windowManager: WindowManager,
    private val layoutType: Int,
    private val onClose: (() -> Unit)? = null,
) {
    private var rootView: FrameLayout? = null
    private var columnView: LinearLayout? = null
    private var cardView: LinearLayout? = null
    private var cardText: TextView? = null
    private var cardLogo: LogoMarkView? = null
    private var badgeDot: View? = null
    private var badgeView: TextView? = null
    private var hintView: TextView? = null
    private var checkBtn: TextView? = null
    private var cardCloseBtn: TextView? = null

    private var capsuleWrap: FrameLayout? = null
    private var haloView: View? = null
    private var capsuleView: LinearLayout? = null
    private var logoMark: LogoMarkView? = null
    private var waveView: WaveformStripView? = null
    private var pauseBtn: TextView? = null
    private var timerView: TextView? = null

    private var params: WindowManager.LayoutParams? = null
    private var session: RecordingSession? = null
    private var recording = false
    private var paused = false
    private var busy = false
    private var capsuleExpanded = false
    private var widthAnim: ValueAnimator? = null
    private var haloAnim: ValueAnimator? = null
    private var snapAnim: ValueAnimator? = null
    private var cardVisible = false
    private var composingStreamed = false
    private var liveText = ""
    private var finalText: String? = null
    private var lastDecision: ImeBridge.Decision? = null
    private var dockSide = 0 // 0 = left edge, 1 = right edge

    private var elapsedMs = 0L
    private var recordStartAt = 0L
    private var pausedStartedAt = 0L
    private var pausedTotalMs = 0L

    var autoCloseAfterFinal = false

    val isAttached: Boolean get() = attached
    private var attached = false
    private val main = Handler(Looper.getMainLooper())

    private val idleWidthDp = 52
    private val expandedWidthDp = 236
    private val waveWidthDp = 110

    private fun dp(v: Int): Int = (v * context.resources.displayMetrics.density).toInt()

    private fun dpf(v: Float): Float = v * context.resources.displayMetrics.density

    /** App theme mode (synced by Flutter) overrides; otherwise system dark. */
    private fun isNight(): Boolean {
        when (DictationConfig.themeMode) {
            "dark" -> return true
            "light" -> return false
        }
        return (context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES
    }

    private fun containsPersian(s: String): Boolean = s.any { it in '\u0600'..'\u06FF' }

    /** Subtle haptic tick on start/stop/final, respecting system haptic setting. */
    private fun haptic(strong: Boolean = false) {
        try {
            val enabled = Settings.System.getInt(context.contentResolver, Settings.System.HAPTIC_FEEDBACK_ENABLED, 1) != 0
            if (!enabled) return
            val vib: Vibrator? = if (Build.VERSION.SDK_INT >= 31) {
                val vm = context.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
                vm?.defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                (context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator)
            }
            if (vib == null || !vib.hasVibrator()) return
            val ms = if (strong) 22L else 12L
            val amp = if (strong) 160 else 95
            if (Build.VERSION.SDK_INT >= 26) {
                vib.vibrate(VibrationEffect.createOneShot(ms, amp))
            } else {
                @Suppress("DEPRECATION")
                vib.vibrate(ms)
            }
        } catch (_: Throwable) {
        }
    }

    private fun gradientDrawable(startColor: Int, endColor: Int, radiusDp: Float, oval: Boolean = false): GradientDrawable {
        return GradientDrawable(GradientDrawable.Orientation.LEFT_RIGHT, intArrayOf(startColor, endColor)).apply {
            if (oval) shape = GradientDrawable.OVAL else cornerRadius = dpf(radiusDp)
        }
    }

    private fun roundedFill(color: Int, radiusDp: Float, strokeColor: Int? = null, strokeWidthDp: Int = 1): GradientDrawable {
        return GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            cornerRadius = dpf(radiusDp)
            setColor(color)
            if (strokeColor != null) setStroke(max(1, dp(strokeWidthDp)), strokeColor)
        }
    }

    private fun copyToClipboard(text: String) {
        try {
            val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
            cm.setPrimaryClip(ClipData.newPlainText("VoiceAccept", text))
        } catch (_: Throwable) {
        }
    }

    private fun openImePicker() {
        try {
            val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
            imm?.showInputMethodPicker()
        } catch (_: Throwable) {
        }
    }

    // -------------------------------------------------------------------------
    // Session
    // -------------------------------------------------------------------------

    private fun ensureSession(): RecordingSession {
        val existing = session
        if (existing != null) return existing
        val s = RecordingSession(
            onState = { rec ->
                recording = rec
                main.post {
                    if (!rec && !busy) stopTimerTicker()
                    updateVisual()
                }
            },
            onLevel = { level -> main.post { updateVisual(level) } },
            onPartial = { text -> main.post { onPartialText(text) } },
            onFinal = { text -> main.post { onFinalText(text) } },
            onError = { msg -> main.post { onErrorText(msg) } },
        )
        session = s
        return s
    }

    // -------------------------------------------------------------------------
    // Lifecycle
    // -------------------------------------------------------------------------

    fun show(entrance: Boolean = true) {
        if (attached) return
        build()
        try {
            windowManager.addView(rootView, params)
            attached = true
            if (entrance) animateIn()
        } catch (_: Throwable) {
            attached = false
        }
    }

    fun hide() {
        if (!attached) return
        attached = false
        stopPulse()
        stopTimerTicker()
        cancelAnim(widthAnim); widthAnim = null
        cancelAnim(snapAnim); snapAnim = null
        if (composingStreamed) {
            ImeBridge.clearComposing()
            composingStreamed = false
        }
        try {
            session?.cancel()
        } catch (_: Throwable) {
        }
        recording = false
        paused = false
        busy = false
        capsuleExpanded = false
        cardVisible = false
        finalText = null
        liveText = ""
        val view = rootView
        rootView = null
        columnView = null
        cardView = null
        cardText = null
        cardLogo = null
        badgeDot = null
        badgeView = null
        hintView = null
        checkBtn = null
        cardCloseBtn = null
        capsuleWrap = null
        haloView = null
        capsuleView = null
        logoMark = null
        waveView = null
        pauseBtn = null
        timerView = null
        try {
            if (view != null) windowManager.removeView(view)
        } catch (_: Throwable) {
        }
    }

    fun release() {
        hide()
        try {
            session?.release()
        } catch (_: Throwable) {
        }
        session = null
    }

    private fun cancelAnim(a: ValueAnimator?) {
        try {
            a?.cancel()
        } catch (_: Throwable) {
        }
    }

    // -------------------------------------------------------------------------
    // Public actions
    // -------------------------------------------------------------------------

    /** Starts or stops dictation (tap on the bubble / volume button). */
    fun toggleRecording() {
        if (!attached) show()
        if (busy) return
        val s = ensureSession()
        if (recording) {
            busy = true
            haptic(true)
            updateBadge(ImeBridge.LISTENING_LABEL, null)
            s.stop(context)
            return
        }
        startRecording(s)
    }

    private fun startRecording(s: RecordingSession) {
        finalText = null
        liveText = ""
        composingStreamed = false
        lastDecision = null
        hideCard()
        elapsedMs = 0L
        pausedTotalMs = 0L
        val ok = s.start(context)
        if (!ok) {
            recording = false
            paused = false
            haptic(false)
            updateVisual()
            return
        }
        recording = true
        paused = false
        recordStartAt = SystemClock.elapsedRealtime()
        haptic(true)
        updateVisual()
        startTimerTicker()
        expandCapsule(true, animate = true)
    }

    /** Pause / resume the active recording without losing the transcribed text. */
    private fun togglePause() {
        if (!recording || busy) return
        val s = ensureSession()
        paused = !paused
        if (paused) {
            s.pause()
            pausedStartedAt = SystemClock.elapsedRealtime()
            stopTimerTicker()
            stopPulse()
            updateBadge("ضبط متوقف شد", null)
        } else {
            s.resume()
            pausedTotalMs += SystemClock.elapsedRealtime() - pausedStartedAt
            startTimerTicker()
            startPulse()
            updateBadge(ImeBridge.LISTENING_LABEL, null)
        }
        haptic(false)
        updateVisual()
    }

    /** Close (×) on the State 3 card: cancels an active dictation, else hides. */
    private fun onCardClosed() {
        if (recording) {
            if (composingStreamed) {
                ImeBridge.clearComposing()
                composingStreamed = false
            }
            try {
                session?.cancel()
            } catch (_: Throwable) {
            }
            recording = false
            paused = false
            busy = false
            stopTimerTicker()
            haptic(false)
            updateVisual()
            expandCapsule(false, animate = true)
        }
        hideCard()
    }

    /** Insert / check (✓) on the State 3 card. */
    private fun onCheckTapped() {
        if (recording) {
            toggleRecording()
            return
        }
        val text = finalText ?: return
        val decision = lastDecision
        haptic(false)
        if (decision != null && decision.route == ImeBridge.Route.DIRECT_COMMIT) {
            hideCard()
            return
        }
        copyToClipboard(text)
        hideCard()
    }

    // -------------------------------------------------------------------------
    // Low-level visual state
    // -------------------------------------------------------------------------

    private fun updateVisual(level: Float? = null) {
        if (level != null) waveView?.level = if (paused) 0f else level
        waveView?.active = recording && !paused
        val showControls = recording
        pauseBtn?.visibility = if (showControls) View.VISIBLE else View.GONE
        timerView?.visibility = if (showControls) View.VISIBLE else View.GONE
        pauseBtn?.text = if (paused) "▶" else "⏸"
        if (recording && paused) stopPulse()
        if (recording && !paused) startPulse()
        if (!recording) stopPulse()
        if (recording != capsuleExpanded) {
            expandCapsule(recording, animate = true)
        }
    }

    private fun updateBadge(text: String, colorOverride: Int?) {
        val badge = badgeView ?: return
        badge.text = text
        val dot = badgeDot
        if (dot != null) {
            val color = colorOverride ?: when (text) {
                ImeBridge.BADGE_INSERTED -> Color.parseColor("#22C55E")
                ImeBridge.BADGE_COPIED -> Color.parseColor("#0EA5E9")
                "در حال رونویسی…" -> Color.parseColor("#F59E0B")
                else -> Color.parseColor("#0EA5E9")
            }
            (dot.background as? GradientDrawable)?.setColor(color)
        }
    }

    private fun showCard(
        text: String,
        badge: String,
        showCheck: Boolean,
        hint: String?,
        isError: Boolean = false,
    ) {
        val card = cardView ?: return
        val t = cardText ?: return
        t.text = text
        val persian = containsPersian(text)
        t.textDirection = if (persian) View.TEXT_DIRECTION_RTL else View.TEXT_DIRECTION_LTR
        t.gravity = if (persian) (Gravity.END or Gravity.TOP) else (Gravity.START or Gravity.TOP)
        updateBadge(badge, if (isError) Color.parseColor("#EF4444") else null)
        checkBtn?.visibility = if (showCheck) View.VISIBLE else View.GONE
        checkBtn?.alpha = if (recording) 0.55f else 1f
        val h = hintView
        if (h != null) {
            if (hint.isNullOrEmpty()) {
                h.visibility = View.GONE
                h.setOnClickListener(null)
            } else {
                h.text = hint
                h.visibility = View.VISIBLE
                h.setOnClickListener { openImePicker() }
            }
        }
        if (!cardVisible) {
            cardVisible = true
            card.visibility = View.VISIBLE
            card.alpha = 0f
            card.translationY = dpf(10f)
            card.animate().alpha(1f).translationY(0f).setDuration(180).start()
        }
    }

    private fun hideCard() {
        val card = cardView ?: return
        if (!cardVisible && card.visibility != View.VISIBLE) return
        cardVisible = false
        card.animate().alpha(0f).translationY(dpf(8f)).setDuration(140)
            .withEndAction { if (!cardVisible) card.visibility = View.GONE }
            .start()
    }

    // -------------------------------------------------------------------------
    // Timer / halo / capsule width animation
    // -------------------------------------------------------------------------

    private val timerRunnable = object : Runnable {
        override fun run() {
            if (!recording || paused) return
            elapsedMs = SystemClock.elapsedRealtime() - recordStartAt - pausedTotalMs
            timerView?.text = ImeBridge.formatTimer(elapsedMs)
            main.postDelayed(this, 250)
        }
    }

    private fun startTimerTicker() {
        stopTimerTicker()
        elapsedMs = pausedTotalMs
        timerView?.text = ImeBridge.formatTimer(elapsedMs)
        main.postDelayed(timerRunnable, 250)
    }

    private fun stopTimerTicker() {
        main.removeCallbacks(timerRunnable)
    }

    private fun startPulse() {
        val h = haloView ?: return
        if (haloAnim != null) return
        h.visibility = View.VISIBLE
        val anim = ValueAnimator.ofFloat(0.22f, 0.85f).apply {
            duration = 900
            repeatCount = ValueAnimator.INFINITE
            repeatMode = ValueAnimator.REVERSE
            addUpdateListener { a -> h.alpha = a.animatedValue as Float }
        }
        haloAnim = anim
        anim.start()
    }

    private fun stopPulse() {
        cancelAnim(haloAnim)
        haloAnim = null
        haloView?.alpha = 0f
    }

    private fun expandCapsule(expanded: Boolean, animate: Boolean) {
        val capsule = capsuleView ?: return
        capsuleExpanded = expanded
        cancelAnim(widthAnim)
        widthAnim = null
        val from = if (capsule.width > 0) capsule.width else if (expanded) dp(idleWidthDp) else dp(expandedWidthDp)
        val to = dp(if (expanded) expandedWidthDp else idleWidthDp)
        if (expanded) {
            waveView?.visibility = View.VISIBLE
            waveView?.alpha = 0f
            waveView?.animate()?.alpha(1f)?.setDuration(160)?.start()
            pauseBtn?.visibility = if (recording) View.VISIBLE else View.GONE
            timerView?.visibility = if (recording) View.VISIBLE else View.GONE
            pauseBtn?.alpha = 0f
            timerView?.alpha = 0f
            pauseBtn?.animate()?.alpha(1f)?.setDuration(160)?.start()
            timerView?.animate()?.alpha(1f)?.setDuration(160)?.start()
        } else {
            waveView?.active = false
            pauseBtn?.visibility = View.GONE
            timerView?.visibility = View.GONE
        }
        if (!animate) {
            val lp = capsule.layoutParams
            lp.width = to
            capsule.layoutParams = lp
            if (!expanded) waveView?.visibility = View.GONE
            rootView?.post { applyDock(false) }
            return
        }
        val anim = ValueAnimator.ofInt(from, to).apply {
            duration = if (expanded) 230L else 190L
            interpolator = DecelerateInterpolator(1.6f)
            addUpdateListener { a ->
                val lp = capsule.layoutParams
                lp.width = a.animatedValue as Int
                capsule.layoutParams = lp
                capsule.requestLayout()
            }
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: android.animation.Animator) {
                    if (!capsuleExpanded) waveView?.visibility = View.GONE
                    rootView?.post { applyDock(false) }
                }
            })
        }
        widthAnim = anim
        anim.start()
        val scaleFrom = if (expanded) 0.94f else 1.04f
        capsule.scaleX = scaleFrom
        capsule.scaleY = scaleFrom
        capsule.animate().scaleX(1f).scaleY(1f).setDuration(230)
            .setInterpolator(OvershootInterpolator(1.5f)).start()
    }

    // -------------------------------------------------------------------------
    // Build
    // -------------------------------------------------------------------------

    private fun build() {
        val night = isNight()
        val cardBg = if (night) 0xE6141C24.toInt() else 0xF2FFFFFF.toInt()
        val cardStroke = if (night) 0x33FFFFFF else Color.parseColor("#DCE7EF")
        val capsuleBg = if (night) 0xF2141C24.toInt() else 0xF5FFFFFF.toInt()
        val capsuleStroke = if (night) 0x30FFFFFF else Color.parseColor("#E2EBF2")
        val textColor = if (night) Color.parseColor("#F1F5F9") else Color.parseColor("#0F172A")
        val mutedColor = if (night) Color.parseColor("#94A3B8") else Color.parseColor("#475569")
        val controlBg = if (night) Color.parseColor("#243241") else Color.parseColor("#EEF4F9")
        val controlStroke = if (night) Color.parseColor("#33465A") else Color.parseColor("#DCE7EF")
        val sky = Color.parseColor("#0EA5E9")
        val green = Color.parseColor("#22C55E")
        val danger = Color.parseColor("#EF4444")
        val dangerEnd = Color.parseColor("#FB923C")

        val root = FrameLayout(context).apply {
            clipChildren = false
            clipToPadding = false
        }

        val column = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            clipChildren = false
            clipToPadding = false
        }
        root.addView(column, FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.WRAP_CONTENT,
            FrameLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = dp(10)
            leftMargin = dp(8)
            rightMargin = dp(8)
            bottomMargin = dp(8)
        })

        // ---- State 3: Live Text / Ready Card --------------------------------
        val card = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(12), dp(10), dp(10), dp(10))
            background = roundedFill(cardBg, 22f, cardStroke, 1)
            elevation = dpf(10f)
            clipChildren = false
            visibility = View.GONE
        }

        val cardTop = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        val smallLogo = LogoMarkView(context).apply {
            setPadding(0, 0, 0, 0)
        }
        cardTop.addView(smallLogo, LinearLayout.LayoutParams(dp(22), dp(22)).apply { marginEnd = dp(9) })

        val bodyText = TextView(context).apply {
            textSize = 13.8f
            setTextColor(textColor)
            setLineSpacing(0f, 1.45f)
            maxLines = 5
            ellipsize = TextUtils.TruncateAt.END
            setPadding(0, 0, dp(6), 0)
        }
        cardTop.addView(bodyText, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))

        val closeCard = TextView(context).apply {
            text = "×"
            textSize = 15f
            gravity = Gravity.CENTER
            setTextColor(mutedColor)
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(if (night) Color.parseColor("#22303D") else Color.parseColor("#EEF4F9"))
            }
            contentDescription = "بستن"
            setOnClickListener { onCardClosed() }
        }
        cardTop.addView(closeCard, LinearLayout.LayoutParams(dp(26), dp(26)))
        card.addView(cardTop)

        val badgeRow = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(0, dp(8), 0, 0)
        }
        val dot = View(context).apply {
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(sky)
            }
        }
        badgeRow.addView(dot, LinearLayout.LayoutParams(dp(7), dp(7)).apply { marginEnd = dp(6) })

        val badge = TextView(context).apply {
            textSize = 11.2f
            setTextColor(mutedColor)
            typeface = android.graphics.Typeface.DEFAULT_BOLD
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
        }
        badgeRow.addView(badge, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))

        val check = TextView(context).apply {
            text = "✓"
            textSize = 16f
            gravity = Gravity.CENTER
            setTextColor(Color.WHITE)
            background = gradientDrawable(sky, green, 0f, oval = true)
            elevation = dpf(2f)
            contentDescription = "درج"
            setOnClickListener { onCheckTapped() }
        }
        badgeRow.addView(check, LinearLayout.LayoutParams(dp(32), dp(32)))
        card.addView(badgeRow)

        val hint = TextView(context).apply {
            textSize = 10.6f
            setTextColor(mutedColor)
            setLineSpacing(0f, 1.35f)
            gravity = Gravity.END
            setPadding(dp(2), dp(7), dp(2), 0)
            visibility = View.GONE
            textDirection = View.TEXT_DIRECTION_RTL
        }
        card.addView(hint, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT))

        // Card width: 272dp (fits 360dp screens with margins).
        column.addView(card, LinearLayout.LayoutParams(dp(272), LinearLayout.LayoutParams.WRAP_CONTENT).apply {
            bottomMargin = dp(8)
            gravity = Gravity.END
        })

        // ---- States 1 & 2: Idle Pill + Listening Capsule --------------------
        val wrap = FrameLayout(context).apply {
            setPadding(dp(4), dp(4), dp(4), dp(4))
            clipChildren = false
            clipToPadding = false
        }
        val halo = View(context).apply {
            background = GradientDrawable(
                GradientDrawable.Orientation.LEFT_RIGHT,
                intArrayOf(0x660EA5E9, 0x6622C55E)
            ).apply {
                cornerRadius = dpf(32f)
            }
            alpha = 0f
            visibility = View.GONE
        }
        wrap.addView(halo, FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT,
            FrameLayout.LayoutParams.MATCH_PARENT
        ))

        val capsule = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(10), dp(8), dp(12), dp(8))
            background = roundedFill(capsuleBg, 30f, capsuleStroke, 1)
            elevation = dpf(10f)
            clipChildren = true
        }

        val mark = LogoMarkView(context)
        capsule.addView(mark, LinearLayout.LayoutParams(dp(22), dp(22)))

        val wave = WaveformStripView(context).apply {
            setBarCount(16)
            visibility = View.GONE
        }
        capsule.addView(wave, LinearLayout.LayoutParams(dp(waveWidthDp), dp(26)).apply {
            marginStart = dp(8)
        })

        val pause = TextView(context).apply {
            text = "⏸"
            textSize = 12f
            gravity = Gravity.CENTER
            setTextColor(textColor)
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(controlBg)
                setStroke(dp(1), controlStroke)
            }
            visibility = View.GONE
            contentDescription = "مکث"
            setOnClickListener { togglePause() }
        }
        capsule.addView(pause, LinearLayout.LayoutParams(dp(28), dp(28)).apply { marginStart = dp(6) })

        val timer = TextView(context).apply {
            text = "0:00"
            textSize = 11.5f
            typeface = android.graphics.Typeface.DEFAULT_BOLD
            setTextColor(mutedColor)
            gravity = Gravity.CENTER
            includeFontPadding = false
            try {
                fontFeatureSettings = "tnum"
            } catch (_: Throwable) {
            }
            visibility = View.GONE
        }
        capsule.addView(timer, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply {
            marginStart = dp(6)
        })

        wrap.addView(capsule, FrameLayout.LayoutParams(dp(idleWidthDp), LinearLayout.LayoutParams.WRAP_CONTENT))

        column.addView(wrap, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.WRAP_CONTENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            gravity = Gravity.END
        })

        // ---- Small close (×) bubble-dismiss button, anchored to the corner --
        val closeSize = dp(20)
        val closeBubble = TextView(context).apply {
            text = "×"
            textSize = 12f
            gravity = Gravity.CENTER
            setTextColor(Color.WHITE)
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(if (night) Color.parseColor("#3A4A5A") else Color.parseColor("#94A3B8"))
            }
            contentDescription = "بستن حباب"
            setOnClickListener {
                val cb = onClose
                if (cb != null) cb() else hide()
            }
        }
        root.addView(closeBubble, FrameLayout.LayoutParams(closeSize, closeSize).apply {
            leftMargin = dp(0)
            topMargin = dp(0)
        })

        // ---- Window params ---------------------------------------------------
        // v1.8.0: NO FLAG_BLUR_BEHIND / FLAG_DIM_BEHIND / blurBehindRadius — the
        // app underneath stays 100% visible and crisp while the bubble is shown.
        val flags = WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
            WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS
        val lp = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            layoutType,
            flags,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = dp(12)
            y = dp(160)
            // Explicitly neutral: never dim or blur what is behind the bubble.
            dimAmount = 0f
            if (Build.VERSION.SDK_INT >= 31) {
                try {
                    blurBehindRadius = 0
                } catch (_: Throwable) {
                }
            }
        }

        // ---- Drag anywhere on the capsule + edge docking ---------------------
        var startX = 0
        var startY = 0
        var touchX = 0f
        var touchY = 0f
        var moved = false
        val dragListener = View.OnTouchListener { _, event ->
            when (event.action) {
                MotionEvent.ACTION_DOWN -> {
                    cancelAnim(snapAnim); snapAnim = null
                    startX = lp.x
                    startY = lp.y
                    touchX = event.rawX
                    touchY = event.rawY
                    moved = false
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = (event.rawX - touchX).toInt()
                    val dy = (event.rawY - touchY).toInt()
                    if (abs(dx) > dp(6) || abs(dy) > dp(6)) moved = true
                    val screenW = context.resources.displayMetrics.widthPixels
                    val w = if (root.width > 0) root.width else dp(idleWidthDp)
                    lp.x = (startX + dx).coerceIn(0, max(0, screenW - w))
                    lp.y = max(0, startY + dy)
                    safeUpdate(root, lp)
                    true
                }
                MotionEvent.ACTION_UP -> {
                    if (!moved) {
                        toggleRecording()
                    } else {
                        val screenW = context.resources.displayMetrics.widthPixels
                        val w = if (root.width > 0) root.width else dp(idleWidthDp)
                        dockSide = if (lp.x + w / 2 < screenW / 2) 0 else 1
                        applyDock(true)
                    }
                    true
                }
                else -> false
            }
        }
        capsule.setOnTouchListener(dragListener)

        rootView = root
        columnView = column
        cardView = card
        cardText = bodyText
        cardLogo = smallLogo
        badgeDot = dot
        badgeView = badge
        hintView = hint
        checkBtn = check
        cardCloseBtn = closeCard
        capsuleWrap = wrap
        haloView = halo
        capsuleView = capsule
        logoMark = mark
        waveView = wave
        pauseBtn = pause
        timerView = timer
        params = lp
        updateVisual()
    }

    private fun safeUpdate(root: View, lp: WindowManager.LayoutParams) {
        try {
            windowManager.updateViewLayout(root, lp)
        } catch (_: Throwable) {
        }
    }

    /** Snap the bubble to the nearest screen edge (left or right). */
    private fun applyDock(animate: Boolean) {
        val root = rootView ?: return
        val lp = params ?: return
        val screenW = context.resources.displayMetrics.widthPixels
        val w = if (root.width > 0) root.width else dp(if (capsuleExpanded) expandedWidthDp else idleWidthDp) + dp(16)
        val margin = dp(4)
        val targetX = if (dockSide == 1) max(margin, screenW - w - margin) else margin
        if (!animate) {
            lp.x = targetX
            safeUpdate(root, lp)
            return
        }
        cancelAnim(snapAnim)
        val fromX = lp.x
        val anim = ValueAnimator.ofInt(fromX, targetX).apply {
            duration = 180L
            interpolator = DecelerateInterpolator(1.8f)
            addUpdateListener { a ->
                lp.x = a.animatedValue as Int
                safeUpdate(root, lp)
            }
        }
        snapAnim = anim
        anim.start()
    }

    private fun animateIn() {
        val v = rootView ?: return
        v.alpha = 0f
        v.scaleX = 0.6f
        v.scaleY = 0.6f
        v.animate()
            .alpha(1f)
            .scaleX(1f)
            .scaleY(1f)
            .setDuration(240)
            .setInterpolator(OvershootInterpolator(1.7f))
            .start()
    }

    // -------------------------------------------------------------------------
    // Transcript callbacks
    // -------------------------------------------------------------------------

    private fun onPartialText(text: String) {
        if (text.isBlank()) return
        liveText = text
        showCard(text, ImeBridge.LISTENING_LABEL, showCheck = false, hint = null)
        // Stream live composing text only when the VoiceAccept keyboard is the
        // active IME; the final commit replaces it (no duplicate words).
        if (recording && !paused && ImeBridge.isImeActive()) {
            if (ImeBridge.setComposingText(text)) composingStreamed = true
        }
    }

    private fun onFinalText(text: String) {
        busy = false
        recording = false
        paused = false
        stopTimerTicker()
        haptic(true)

        val imeActive = ImeBridge.isImeActive()
        var commitOk = false
        if (imeActive) {
            commitOk = ImeBridge.commitText(text)
            composingStreamed = false
        } else if (composingStreamed) {
            ImeBridge.clearComposing()
            composingStreamed = false
        }
        val decision = ImeBridge.routeFinal(imeActive, commitOk, text)
        lastDecision = decision
        finalText = text
        liveText = text
        if (decision.copyToClipboard) {
            copyToClipboard(text)
        }
        updateVisual()
        expandCapsule(false, animate = true)
        if (decision.showCard) {
            showCard(text, decision.badge, showCheck = true, hint = decision.hint)
        } else {
            hideCard()
        }
        if (autoCloseAfterFinal) {
            autoCloseAfterFinal = false
            main.postDelayed({
                if (!recording) {
                    val cb = onClose
                    if (cb != null) cb() else hide()
                }
            }, 1400)
        }
    }

    private fun onErrorText(msg: String) {
        busy = false
        recording = false
        paused = false
        stopTimerTicker()
        if (composingStreamed) {
            ImeBridge.clearComposing()
            composingStreamed = false
        }
        haptic(false)
        updateVisual()
        expandCapsule(false, animate = true)
        showCard(msg, "خطا", showCheck = false, hint = null, isError = true)
    }
}
