/*
 * VoiceAccept v1.8.0 — classic Android View renderer for the FlorisBoard
 * layouts. The layout data / key model is adapted from FlorisBoard
 * (https://github.com/florisboard/florisboard, Apache-2.0); unlike
 * FlorisBoard's Jetpack Compose keyboard this view uses only the platform
 * View system so no Compose runtime or extra dependency is added to the APK.
 * See THIRD_PARTY_NOTICES.md.
 */

package com.parsgrand.voiceaccept.keyboard

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import android.os.Handler
import android.os.Looper
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration

/** Loads the bundled FlorisBoard layout JSON assets once per process. */
object FlorisKeyboardAssets {
    @Volatile
    private var cached: LayoutAssets? = null

    fun load(context: Context): LayoutAssets {
        cached?.let { return it }
        val dir = "floris/keyboard"
        fun read(name: String): String =
            context.assets.open("$dir/$name").bufferedReader(Charsets.UTF_8).use { it.readText() }
        val assets = LayoutAssets(
            qwertyRows = FlorisLayoutParser.parseLayout(read("qwerty.json")),
            persianRows = FlorisLayoutParser.parseLayout(read("persian.json")),
            modQwerty = FlorisLayoutParser.parseLayout(read("mod_qwerty.json")),
            modPersian = FlorisLayoutParser.parseLayout(read("mod_persian.json")),
            symbolsLtr = FlorisLayoutParser.parseLayout(read("symbols_ltr.json"), direction = LayoutDirection.LTR),
            symbolsRtl = FlorisLayoutParser.parseLayout(read("symbols_rtl.json"), direction = LayoutDirection.RTL),
        )
        cached = assets
        return assets
    }
}

class FlorisKeyboardView(context: Context) : View(context) {

    interface Listener {
        fun onKey(key: KeyData)
        fun onVoiceInput()
        fun onLanguageChanged(language: KeyboardLanguage)
    }

    var listener: Listener? = null

    private val assets = FlorisKeyboardAssets.load(context)

    var language: KeyboardLanguage = KeyboardLanguage.PERSIAN
        private set
    var layer: KeyboardLayer = KeyboardLayer.CHARACTERS
        private set
    var shifted: Boolean = false
        private set
    private var recording = false

    private var rows: List<List<KeyData>> = emptyList()
    private val keyRects = ArrayList<Pair<KeyData, RectF>>()

    private val keyPaint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val textPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        textAlign = Paint.Align.CENTER
        typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
    }
    private val borderPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }

    private var pressedIndex = -1
    private var downX = 0f
    private var downY = 0f
    private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop
    private val handler = Handler(Looper.getMainLooper())
    private var repeatRunnable: Runnable? = null

    init {
        isClickable = true
        rebuild()
    }

    private fun dp(v: Float): Float = v * resources.displayMetrics.density

    private fun isNight(): Boolean =
        (resources.configuration.uiMode and android.content.res.Configuration.UI_MODE_NIGHT_MASK) ==
            android.content.res.Configuration.UI_MODE_NIGHT_YES

    fun setLanguage(lang: KeyboardLanguage) {
        if (language == lang) return
        language = lang
        layer = KeyboardLayer.CHARACTERS
        shifted = false
        rebuild()
    }

    fun setRecording(value: Boolean) {
        if (recording == value) return
        recording = value
        invalidate()
    }

    private fun rebuild() {
        rows = FlorisKeyboardLayouts.build(language, layer, shifted, assets)
        keyRects.clear()
        requestLayout()
        invalidate()
    }

    private val rowHeightDp = 54f
    private val keyGapDp = 5f
    private val edgeGapDp = 4f

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val w = resolveSize(dp(360f).toInt(), widthMeasureSpec)
        val h = (rows.size * dp(rowHeightDp) + dp(2f)).toInt()
        setMeasuredDimension(w, h)
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        layoutKeys(w.toFloat())
    }

    private fun layoutKeys(w: Float) {
        keyRects.clear()
        if (w <= 0f || rows.isEmpty()) return
        val edge = dp(edgeGapDp)
        val gap = dp(keyGapDp)
        val availW = w - 2 * edge
        val rh = dp(rowHeightDp)
        val rtl = language.direction == LayoutDirection.RTL
        for ((r, row) in rows.withIndex()) {
            val top = r * rh
            val n = row.size
            if (n == 0) continue
            val weights = FloatArray(n) { FlorisKeyboardLayouts.weightOf(row[it], language) }
            val total = weights.sum().coerceAtLeast(0.01f)
            val usable = availW - gap * (n - 1)
            var cursor = edge
            for (slot in 0 until n) {
                val ki = if (rtl) n - 1 - slot else slot
                val kw = usable * (weights[ki] / total)
                // Small breathing margin inside the row height.
                val rect = RectF(cursor, top + dp(2f), cursor + kw, top + rh - dp(2f))
                keyRects.add(row[ki] to rect)
                cursor += kw + gap
            }
        }
    }

    private fun keyIndexAt(x: Float, y: Float): Int {
        for (i in keyRects.indices) {
            if (keyRects[i].second.contains(x, y)) return i
        }
        return -1
    }

    override fun onTouchEvent(event: MotionEvent): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                if (keyRects.isEmpty() && width > 0) layoutKeys(width.toFloat())
                pressedIndex = keyIndexAt(event.x, event.y)
                downX = event.x
                downY = event.y
                if (pressedIndex >= 0) {
                    performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                    val key = keyRects[pressedIndex].first
                    if (key.code == KeyCode.DELETE) startDeleteRepeat(key)
                    invalidate()
                }
                return true
            }
            MotionEvent.ACTION_MOVE -> {
                if (pressedIndex >= 0) {
                    if (kotlin.math.abs(event.x - downX) > touchSlop || kotlin.math.abs(event.y - downY) > touchSlop) {
                        if (!keyRects[pressedIndex].second.contains(event.x, event.y) &&
                            keyRects[pressedIndex].first.code != KeyCode.DELETE
                        ) {
                            pressedIndex = -1
                            invalidate()
                        }
                    }
                }
                return true
            }
            MotionEvent.ACTION_UP -> {
                stopDeleteRepeat()
                val idx = pressedIndex
                pressedIndex = -1
                if (idx >= 0 && idx < keyRects.size && keyRects[idx].second.contains(event.x, event.y)) {
                    val key = keyRects[idx].first
                    if (key.code != KeyCode.DELETE) handleKey(key)
                }
                invalidate()
                return true
            }
            MotionEvent.ACTION_CANCEL -> {
                stopDeleteRepeat()
                pressedIndex = -1
                invalidate()
                return true
            }
        }
        return super.onTouchEvent(event)
    }

    private fun startDeleteRepeat(key: KeyData) {
        stopDeleteRepeat()
        val r = object : Runnable {
            override fun run() {
                listener?.onKey(key)
                handler.postDelayed(this, 55L)
            }
        }
        repeatRunnable = r
        handler.postDelayed(r, 400L)
    }

    private fun stopDeleteRepeat() {
        repeatRunnable?.let { handler.removeCallbacks(it) }
        repeatRunnable = null
    }

    private fun handleKey(key: KeyData) {
        when {
            key.type == KeyType.PLACEHOLDER -> return
            key.code == KeyCode.SHIFT -> {
                shifted = !shifted
                rebuild()
            }
            key.code == KeyCode.CAPS_LOCK -> {
                shifted = true
                rebuild()
            }
            key.code == KeyCode.LANGUAGE_SWITCH -> {
                language = language.toggled()
                layer = KeyboardLayer.CHARACTERS
                shifted = false
                rebuild()
                listener?.onLanguageChanged(language)
            }
            key.code == KeyCode.VIEW_SYMBOLS -> {
                layer = KeyboardLayer.SYMBOLS
                rebuild()
            }
            key.code == KeyCode.VIEW_CHARACTERS -> {
                layer = KeyboardLayer.CHARACTERS
                rebuild()
            }
            key.code == KeyCode.VOICE_INPUT -> listener?.onVoiceInput()
            else -> {
                listener?.onKey(key)
                if (shifted && layer == KeyboardLayer.CHARACTERS && key.type == KeyType.CHARACTER &&
                    key.code != KeyCode.SPACE && key.code != KeyCode.HALF_SPACE
                ) {
                    shifted = false
                    rebuild()
                }
            }
        }
    }

    private fun displayLabel(key: KeyData): String {
        return when {
            key.type == KeyType.PLACEHOLDER -> ""
            key.code == KeyCode.DELETE -> "⌫"
            key.code == KeyCode.ENTER -> "⏎"
            key.code == KeyCode.SHIFT -> "⇧"
            key.code == KeyCode.VIEW_SYMBOLS -> "?123"
            key.code == KeyCode.VIEW_CHARACTERS -> if (language == KeyboardLanguage.PERSIAN) "حروف" else "ABC"
            key.code == KeyCode.LANGUAGE_SWITCH -> if (language == KeyboardLanguage.PERSIAN) "EN" else "فا"
            key.code == KeyCode.VOICE_INPUT -> if (recording) "■" else "🎙"
            key.code == KeyCode.SPACE -> "فاصله"
            key.code == KeyCode.HALF_SPACE -> "نیم‌فاصله"
            key.label.isEmpty() && key.code >= KeyCode.SPACE -> key.textToCommit()
            else -> key.label
        }
    }

    private fun isSpecialKey(key: KeyData): Boolean =
        key.type != KeyType.CHARACTER || key.code < KeyCode.SPACE ||
            key.code == KeyCode.SPACE || key.code == KeyCode.HALF_SPACE

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        if (keyRects.isEmpty() && width > 0) layoutKeys(width.toFloat())
        val night = isNight()
        val card = if (night) Color.parseColor("#1A2530") else Color.parseColor("#FFFFFF")
        val special = if (night) Color.parseColor("#243240") else Color.parseColor("#E4EDF4")
        val border = if (night) Color.parseColor("#2C3B4A") else Color.parseColor("#DCE7EF")
        val textColor = if (night) Color.parseColor("#F1F5F9") else Color.parseColor("#0F172A")
        val muted = if (night) Color.parseColor("#A9B7C6") else Color.parseColor("#475569")
        val sky = if (night) Color.parseColor("#38BDF8") else Color.parseColor("#0EA5E9")
        val green = if (night) Color.parseColor("#34D399") else Color.parseColor("#22C55E")
        val danger = Color.parseColor("#EF4444")
        borderPaint.strokeWidth = dp(1f)
        val radius = dp(9f)

        for (i in keyRects.indices) {
            val key = keyRects[i].first
            if (key.type == KeyType.PLACEHOLDER) continue
            val rect = keyRects[i].second
            val pressed = i == pressedIndex
            val specialKey = isSpecialKey(key)
            var bg = if (specialKey) special else card
            var fg = if (specialKey) textColor else textColor
            if (key.code == KeyCode.VOICE_INPUT) {
                bg = if (recording) danger else sky
                fg = Color.WHITE
            } else if (key.code == KeyCode.SHIFT && shifted) {
                bg = sky
                fg = Color.WHITE
            }
            if (pressed) {
                bg = if (key.code == KeyCode.VOICE_INPUT) {
                    if (recording) danger else green
                } else {
                    mix(bg, sky, 0.28f)
                }
            }
            keyPaint.style = Paint.Style.FILL
            keyPaint.color = bg
            canvas.drawRoundRect(rect, radius, radius, keyPaint)
            if (!specialKey && key.code != KeyCode.VOICE_INPUT) {
                borderPaint.color = border
                canvas.drawRoundRect(rect, radius, radius, borderPaint)
            }
            val label = displayLabel(key)
            if (label.isEmpty()) continue
            val isLong = label.length > 2
            textPaint.color = if (specialKey) muted.useIf(key.code == KeyCode.DELETE || key.code == KeyCode.ENTER || key.code == KeyCode.VOICE_INPUT, fg) else fg
            textPaint.textSize = when {
                key.code == KeyCode.VOICE_INPUT -> dp(20f)
                isLong -> dp(11.5f)
                specialKey -> dp(17f)
                language == KeyboardLanguage.PERSIAN -> dp(21f)
                else -> dp(20f)
            }
            val baseline = rect.centerY() - (textPaint.descent() + textPaint.ascent()) / 2f
            canvas.drawText(label, rect.centerX(), baseline, textPaint)
        }
    }

    private fun Int.useIf(cond: Boolean, other: Int): Int = if (cond) other else this

    private fun mix(a: Int, b: Int, t: Float): Int {
        val ar = Color.red(a); val ag = Color.green(a); val ab = Color.blue(a)
        val br = Color.red(b); val bg = Color.green(b); val bb = Color.blue(b)
        return Color.rgb(
            (ar + (br - ar) * t).toInt().coerceIn(0, 255),
            (ag + (bg - ag) * t).toInt().coerceIn(0, 255),
            (ab + (bb - ab) * t).toInt().coerceIn(0, 255),
        )
    }

    override fun onDetachedFromWindow() {
        stopDeleteRepeat()
        super.onDetachedFromWindow()
    }
}
