package com.parsgrand.voiceaccept

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Shader
import android.view.View
import kotlin.math.max

/**
 * Compact rounded bar waveform strip used by the Bento Glass floating bubble
 * and the VoiceAccept keyboard (IME). Bars use the signature sky-blue
 * (#0EA5E9) → emerald-green (#22C55E) gradient (lighter sky/emerald tones in
 * dark mode) while active and a calm slate tint when idle.
 *
 * v1.8.0: every bar height comes from the REAL microphone RMS history —
 * [level] is fed by `RecordingSession` every 50 ms (already mapped to 0..1 by
 * [WaveformMath.levelFromRms]), smoothed by [WaveformMath.follow] and pushed
 * into the bar ring buffer. The synthetic sine-wave oscillation of v1.7.0 is
 * gone: when the user is silent the bars settle to a calm flat line, and when
 * they speak the bars visibly rise with the measured voice level.
 */
class WaveformStripView(context: Context) : View(context) {

    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private var barCount = 22
    private val idleColor = Color.parseColor("#CBD5E1")
    private val idleColorDark = Color.parseColor("#3B4A5A")

    private var shaderWidth = 0f

    private fun isDark(): Boolean =
        (resources.configuration.uiMode and android.content.res.Configuration.UI_MODE_NIGHT_MASK) ==
            android.content.res.Configuration.UI_MODE_NIGHT_YES

    private fun buildShader(w: Float): Shader {
        val dark = isDark()
        val start = if (dark) Color.parseColor("#38BDF8") else Color.parseColor("#0EA5E9")
        val end = if (dark) Color.parseColor("#34D399") else Color.parseColor("#22C55E")
        shaderWidth = w
        return LinearGradient(0f, 0f, w.coerceAtLeast(1f), 0f, start, end, Shader.TileMode.CLAMP)
    }

    private var levelValue = 0f
    private var displayed = 0f
    private var activeValue = false
    private var bars = FloatArray(22)

    /** Newest smoothed real-RMS level (0..1); each call shifts one bar in. */
    var level: Float
        get() = levelValue
        set(value) {
            val v = if (value.isFinite()) value.coerceIn(0f, 1f) else 0f
            levelValue = v
            displayed = WaveformMath.follow(displayed, v)
            if (activeValue) {
                if (bars.size != barCount) bars = FloatArray(barCount)
                // Shift left by one bar and append the new measured level.
                System.arraycopy(bars, 1, bars, 0, bars.size - 1)
                bars[bars.size - 1] = displayed
                invalidate()
            }
        }

    var active: Boolean
        get() = activeValue
        set(value) {
            if (value == activeValue) return
            activeValue = value
            if (value) {
                displayed = 0f
                bars = FloatArray(barCount)
            } else {
                displayed = 0f
                bars = FloatArray(barCount)
            }
            invalidate()
        }

    /** Optional bar count (e.g. fewer bars inside the compact capsule). */
    fun setBarCount(count: Int) {
        barCount = count.coerceIn(4, 64)
        bars = FloatArray(barCount)
        invalidate()
    }

    private fun dp(v: Float): Float = v * resources.displayMetrics.density

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val w = resolveSize(dp(68f).toInt(), widthMeasureSpec)
        val h = resolveSize(dp(26f).toInt(), heightMeasureSpec)
        setMeasuredDimension(w, h)
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val w = width.toFloat()
        val h = height.toFloat()
        if (w <= 0f || h <= 0f) return
        if (bars.size != barCount) bars = FloatArray(barCount)
        val dark = isDark()
        val n = barCount
        val barW = max(dp(2f), w / (n * 2.05f))
        val gap = (w - n * barW) / (n - 1).coerceAtLeast(1)
        val mid = h / 2f

        if (activeValue && shaderWidth != w) paint.shader = buildShader(w)

        for (i in 0 until n) {
            val v = if (activeValue) bars[i].coerceIn(0f, 1f) else 0f
            // Height is purely the measured RMS (silence ≈ thin line).
            val frac = if (activeValue) WaveformMath.barHeightFraction(v) else WaveformMath.barHeightFraction(0f) * 0.75f
            val barH = max(dp(2.4f), frac * (h - dp(2f)))
            val x = i * (barW + gap)
            val rect = RectF(x, mid - barH / 2f, x + barW, mid + barH / 2f)
            if (activeValue) {
                if (paint.shader == null) paint.shader = buildShader(w)
                paint.color = if (dark) Color.parseColor("#38BDF8") else Color.parseColor("#0EA5E9")
            } else {
                paint.shader = null
                paint.color = if (dark) idleColorDark else idleColor
            }
            canvas.drawRoundRect(rect, barW / 2f, barW / 2f, paint)
        }
    }

    override fun onDetachedFromWindow() {
        super.onDetachedFromWindow()
    }
}
