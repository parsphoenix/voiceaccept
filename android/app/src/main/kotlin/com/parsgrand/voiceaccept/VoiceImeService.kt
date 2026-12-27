package com.parsgrand.voiceaccept

import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.inputmethodservice.InputMethodService
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.EditorInfo
import android.widget.LinearLayout
import android.widget.TextView
import com.parsgrand.voiceaccept.keyboard.FlorisKeyboardView
import com.parsgrand.voiceaccept.keyboard.KeyCode
import com.parsgrand.voiceaccept.keyboard.KeyData
import com.parsgrand.voiceaccept.keyboard.KeyboardLanguage

/**
 * VoiceAccept keyboard (InputMethodService).
 *
 * v1.8.0 — the app's own minimal keyboard was replaced by a FlorisBoard-based
 * keyboard: the English (QWERTY) and Persian (فارسی) character layouts, the
 * modifier bottom row and the symbol layers come from FlorisBoard's layout
 * JSONs (Apache-2.0, see THIRD_PARTY_NOTICES.md) and are rendered with a
 * classic Android View ([FlorisKeyboardView], no Jetpack Compose). The
 * VoiceAccept dictation strip — gradient mic button, real-RMS waveform,
 * live text insertion and the floating-bubble bridge — stays attached on top:
 * tap the keyboard's mic key or the header mic button to start/stop dictation;
 * live partial text is shown via setComposingText() and the final text is
 * committed with commitText(), both from the keyboard and from the bubble
 * (ImeBridge.Host).
 */
class VoiceImeService : InputMethodService(), ImeBridge.Host, FlorisKeyboardView.Listener {

    private lateinit var session: RecordingSession
    private var statusText: TextView? = null
    private var micButton: TextView? = null
    private var langButton: TextView? = null
    private var hintText: TextView? = null
    private var waveView: WaveformStripView? = null
    private var keyboardView: FlorisKeyboardView? = null

    private var recording = false
    private var composingActive = false
    private var busy = false
    private var langOverride: String? = null

    private val danger = Color.parseColor("#EF4444")
    private val dangerEnd = Color.parseColor("#FB923C")

    private val mainHandler = Handler(Looper.getMainLooper())

    private fun isNight(): Boolean =
        (resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES

    private fun dp(v: Int): Int = (v * resources.displayMetrics.density).toInt()

    private fun panelColor(): Int = if (isNight()) Color.parseColor("#0A0F14") else Color.parseColor("#F4F8FB")
    private fun cardColor(): Int = if (isNight()) Color.parseColor("#131B23") else Color.parseColor("#FFFFFF")
    private fun cardAltColor(): Int = if (isNight()) Color.parseColor("#1A2530") else Color.parseColor("#EDF4F9")
    private fun borderColor(): Int = if (isNight()) Color.parseColor("#22303D") else Color.parseColor("#E2EBF2")
    private fun textColor(): Int = if (isNight()) Color.parseColor("#F1F5F9") else Color.parseColor("#0F172A")
    private fun mutedColor(): Int = if (isNight()) Color.parseColor("#94A3B8") else Color.parseColor("#475569")

    private fun rounded(color: Int, radiusDp: Int = 12): GradientDrawable {
        return GradientDrawable().apply {
            setColor(color)
            cornerRadius = dp(radiusDp).toFloat()
        }
    }

    private fun cardDrawable(color: Int, radiusDp: Int = 16): GradientDrawable {
        return GradientDrawable().apply {
            setColor(color)
            cornerRadius = dp(radiusDp).toFloat()
            setStroke(dp(1), borderColor())
        }
    }

    private fun brandGradient(radiusDp: Int = 12, oval: Boolean = false): GradientDrawable {
        val start = if (isNight()) Color.parseColor("#38BDF8") else Color.parseColor("#0EA5E9")
        val end = if (isNight()) Color.parseColor("#34D399") else Color.parseColor("#22C55E")
        return GradientDrawable(GradientDrawable.Orientation.LEFT_RIGHT, intArrayOf(start, end)).apply {
            if (oval) shape = GradientDrawable.OVAL else cornerRadius = dp(radiusDp).toFloat()
        }
    }

    private fun dangerGradient(oval: Boolean = false): GradientDrawable {
        return GradientDrawable(GradientDrawable.Orientation.LEFT_RIGHT, intArrayOf(danger, dangerEnd)).apply {
            if (oval) shape = GradientDrawable.OVAL else cornerRadius = dp(16).toFloat()
        }
    }

    override fun onCreate() {
        super.onCreate()
        DictationConfig.load(this)
        // v1.7.0: expose a safe in-process bridge so the floating bubble can
        // commit text straight into the focused field while this keyboard is
        // active (no AccessibilityService involved).
        ImeBridge.register(this)
        session = RecordingSession(
            onState = { rec ->
                recording = rec
                mainHandler.post { updateMicVisual() }
            },
            onLevel = { level -> mainHandler.post { updateMicVisual(level) } },
            onPartial = { text -> mainHandler.post { onPartialText(text) } },
            onFinal = { text -> mainHandler.post { onFinalText(text) } },
            onError = { msg -> mainHandler.post { onErrorText(msg) } },
        )
    }

    override fun onCreateInputView(): View {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(8), dp(6), dp(8), dp(6))
            background = GradientDrawable().apply {
                setColor(panelColor())
                cornerRadii = floatArrayOf(
                    dp(22).toFloat(), dp(22).toFloat(),
                    dp(22).toFloat(), dp(22).toFloat(),
                    0f, 0f, 0f, 0f
                )
            }
        }

        // Header card: gradient mic + real-RMS waveform strip + language pill
        val header = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(7), dp(5), dp(7), dp(5))
            background = cardDrawable(cardColor(), 20)
        }

        micButton = TextView(this).apply {
            text = "🎙"
            textSize = 19f
            gravity = Gravity.CENTER
            setTextColor(Color.WHITE)
            background = brandGradient(0, oval = true)
            elevation = dp(3).toFloat()
            setOnClickListener { toggleRecording() }
        }
        header.addView(micButton, LinearLayout.LayoutParams(dp(42), dp(42)))

        waveView = WaveformStripView(this).apply { setBarCount(22) }
        header.addView(waveView, LinearLayout.LayoutParams(0, dp(26), 1f).apply {
            marginStart = dp(8)
            marginEnd = dp(8)
        })

        langButton = TextView(this).apply {
            text = "FA"
            setTextColor(textColor())
            textSize = 12f
            setTypeface(typeface, Typeface.BOLD)
            gravity = Gravity.CENTER
            background = cardDrawable(cardAltColor(), 12)
            setPadding(dp(10), dp(5), dp(10), dp(5))
            setOnClickListener { toggleLanguage() }
        }
        header.addView(langButton)

        root.addView(header, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))

        // Status + live preview (kept compact so the keyboard stays roomy)
        statusText = TextView(this).apply {
            text = "VoiceAccept — میکروفن کیبورد را بزنید"
            setTextColor(mutedColor())
            textSize = 10f
            gravity = Gravity.START or Gravity.CENTER_VERTICAL
            maxLines = 1
            setPadding(dp(6), dp(4), dp(6), 0)
        }
        root.addView(statusText, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))

        hintText = TextView(this).apply {
            text = ""
            setTextColor(textColor())
            textSize = 13.5f
            gravity = Gravity.START or Gravity.CENTER_VERTICAL
            maxLines = 2
            minHeight = dp(30)
            visibility = View.GONE
            setPadding(dp(10), dp(5), dp(10), dp(5))
            background = cardDrawable(cardColor(), 14)
        }
        root.addView(hintText, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
            topMargin = dp(3)
            bottomMargin = dp(2)
        })

        // FlorisBoard-based keyboard (QWERTY + فارسی + symbols + mic key)
        val kb = FlorisKeyboardView(this).apply {
            listener = this@VoiceImeService
        }
        keyboardView = kb
        root.addView(kb, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
            topMargin = dp(4)
        })

        updateLangLabel()
        applyLanguageFromConfig()
        return root
    }

    private fun applyLanguageFromConfig() {
        val lang = langOverride ?: DictationConfig.language
        val target = if (lang.trim().lowercase().startsWith("en")) KeyboardLanguage.ENGLISH else KeyboardLanguage.PERSIAN
        keyboardView?.setLanguage(target)
        updateLangLabel()
    }

    private fun updateLangLabel() {
        val lang = langOverride ?: DictationConfig.language
        langButton?.text = if (lang.trim().lowercase().startsWith("en")) "EN" else "FA"
    }

    private fun toggleLanguage() {
        val current = langOverride ?: DictationConfig.language
        val next = if (current.trim().lowercase().startsWith("en")) "fa" else "en"
        langOverride = next
        DictationConfig.language = next
        updateLangLabel()
        keyboardView?.setLanguage(if (next == "en") KeyboardLanguage.ENGLISH else KeyboardLanguage.PERSIAN)
        statusText?.text = if (next == "en") "زبان: انگلیسی" else "زبان: فارسی + انگلیسی"
    }

    private fun updateMicVisual(level: Float? = null) {
        if (level != null) {
            waveView?.level = level
        }
        waveView?.active = recording
        keyboardView?.setRecording(recording)
        val btn = micButton ?: return
        if (recording) {
            btn.text = "■"
            btn.background = dangerGradient(oval = true)
            btn.alpha = if (level != null) (0.85f + 0.15f * level) else 1f
        } else {
            btn.text = if (busy) "…" else "🎙"
            btn.background = brandGradient(0, oval = true)
            btn.alpha = 1f
        }
    }

    private fun toggleRecording() {
        if (busy) return
        if (recording) {
            busy = true
            updateMicVisual()
            statusText?.text = "در حال رونویسی نهایی…"
            session.stop(this)
            return
        }
        partialCommitted = ""
        composingActive = false
        statusText?.text = "در حال شنیدن… دوباره بزنید تا تمام شود"
        val ok = session.start(this)
        if (!ok) {
            statusText?.text = "شروع ضبط ناموفق بود"
        } else {
            recording = true
            updateMicVisual()
        }
    }

    private var partialCommitted = ""

    private fun onPartialText(text: String) {
        val ic = currentInputConnection ?: return
        if (text.isEmpty()) return
        ic.setComposingText(text, 1)
        composingActive = true
        hintText?.text = text
        hintText?.visibility = View.VISIBLE
        statusText?.text = "در حال شنیدن… (متن خاکستری تثبیت نشده)"
    }

    private fun onFinalText(text: String) {
        busy = false
        recording = false
        val ic = currentInputConnection
        if (ic != null && text.isNotEmpty()) {
            ic.setComposingText(text, 1)
            ic.commitText("$text ", 1)
        }
        composingActive = false
        hintText?.text = text
        hintText?.visibility = if (text.isEmpty()) View.GONE else View.VISIBLE
        statusText?.text = "✓ متن درج شد"
        updateMicVisual()
    }

    private fun onErrorText(msg: String) {
        busy = false
        recording = false
        statusText?.text = msg
        hintText?.visibility = View.GONE
        updateMicVisual()
    }

    // -------------------------------------------------------------------------
    // FlorisKeyboardView.Listener — regular typing on the FlorisBoard layout
    // -------------------------------------------------------------------------

    override fun onKey(key: KeyData) {
        when {
            key.code == KeyCode.DELETE -> backspace()
            key.code == KeyCode.ENTER -> enter()
            key.code == KeyCode.ARROW_LEFT -> {
                val ic = currentInputConnection ?: return
                ic.sendKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_DPAD_LEFT))
                ic.sendKeyEvent(KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_DPAD_LEFT))
            }
            key.code == KeyCode.ARROW_RIGHT -> {
                val ic = currentInputConnection ?: return
                ic.sendKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_DPAD_RIGHT))
                ic.sendKeyEvent(KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_DPAD_RIGHT))
            }
            key.type == com.parsgrand.voiceaccept.keyboard.KeyType.CHARACTER || key.code >= KeyCode.SPACE -> {
                val ic = currentInputConnection ?: return
                if (composingActive) {
                    ic.finishComposingText()
                    composingActive = false
                }
                val text = key.textToCommit()
                if (text.isNotEmpty()) ic.commitText(text, 1)
            }
        }
    }

    override fun onVoiceInput() {
        toggleRecording()
    }

    override fun onLanguageChanged(language: KeyboardLanguage) {
        val code = if (language == KeyboardLanguage.ENGLISH) "en" else "fa"
        langOverride = code
        DictationConfig.language = code
        updateLangLabel()
        statusText?.text = if (code == "en") "زبان: انگلیسی" else "زبان: فارسی + انگلیسی"
    }

    private fun backspace() {
        val ic = currentInputConnection ?: return
        if (composingActive) {
            ic.setComposingText("", 1)
            ic.finishComposingText()
            composingActive = false
            hintText?.text = ""
            hintText?.visibility = View.GONE
            return
        }
        ic.deleteSurroundingText(1, 0)
    }

    private fun enter() {
        val ic = currentInputConnection ?: return
        if (composingActive) {
            ic.finishComposingText()
            composingActive = false
        }
        val action = currentInputEditorInfo?.imeOptions?.and(EditorInfo.IME_MASK_ACTION) ?: EditorInfo.IME_ACTION_NONE
        if (action != EditorInfo.IME_ACTION_NONE && action != EditorInfo.IME_ACTION_UNSPECIFIED) {
            ic.performEditorAction(action)
        } else {
            ic.sendKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_ENTER))
            ic.sendKeyEvent(KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_ENTER))
        }
    }

    override fun onStartInputView(info: EditorInfo?, restarting: Boolean) {
        super.onStartInputView(info, restarting)
        DictationConfig.load(this)
        langOverride = null
        composingActive = false
        busy = false
        recording = false
        hintText?.text = ""
        hintText?.visibility = View.GONE
        statusText?.text = "VoiceAccept — میکروفن کیبورد را بزنید"
        applyLanguageFromConfig()
        updateMicVisual()
    }

    override fun onFinishInputView(finishingInput: Boolean) {
        if (recording) {
            session.cancel()
            recording = false
        }
        super.onFinishInputView(finishingInput)
    }

    // -------------------------------------------------------------------------
    // v1.7.0 ImeBridge.Host — direct insertion from the floating bubble
    // -------------------------------------------------------------------------

    /**
     * Active only when the VoiceAccept keyboard view is showing with a live
     * input connection AND this keyboard's own mic is not recording (so the
     * bubble and the IME never fight over the same InputConnection).
     */
    override fun isImeActive(): Boolean {
        if (recording) return false
        return try {
            isInputViewShown && currentInputConnection != null
        } catch (_: Throwable) {
            false
        }
    }

    override fun setComposingText(text: String): Boolean {
        if (recording) return false
        val ic = currentInputConnection ?: return false
        return try {
            ic.setComposingText(text, 1)
            composingActive = true
            hintText?.text = text
            hintText?.visibility = View.VISIBLE
            statusText?.text = "در حال شنیدن… (متن خاکستری از حباب)"
            true
        } catch (_: Throwable) {
            false
        }
    }

    override fun commitText(text: String): Boolean {
        if (recording) return false
        val ic = currentInputConnection ?: return false
        return try {
            // Replace any composing text streamed from the bubble, then commit
            // once — no duplicated words.
            ic.setComposingText("", 1)
            ic.finishComposingText()
            composingActive = false
            val out = if (text.endsWith(" ") || text.endsWith("\n")) text else "$text "
            ic.commitText(out, 1)
            hintText?.text = text
            hintText?.visibility = View.VISIBLE
            statusText?.text = "✓ متن از حباب درج شد"
            true
        } catch (_: Throwable) {
            false
        }
    }

    override fun clearComposing(): Boolean {
        val ic = currentInputConnection ?: return false
        return try {
            ic.setComposingText("", 1)
            ic.finishComposingText()
            composingActive = false
            hintText?.text = ""
            hintText?.visibility = View.GONE
            statusText?.text = "VoiceAccept — میکروفن کیبورد را بزنید"
            true
        } catch (_: Throwable) {
            false
        }
    }

    override fun onDestroy() {
        ImeBridge.unregister(this)
        session.release()
        super.onDestroy()
    }
}
