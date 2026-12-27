package com.parsgrand.voiceaccept

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Shader
import android.view.View

/**
 * v1.7.0 — the clean blue-green 4-bar VoiceAccept logo mark (same flat
 * blue → emerald gradient as the launcher icon / app logo) used inside the
 * floating bubble's idle pill, listening capsule and live text card.
 */
class LogoMarkView(context: Context) : View(context) {

    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val heights = floatArrayOf(0.56f, 1f, 0.78f, 0.46f)
    private val shader: Shader by lazy {
        LinearGradient(
            0f, 0f, width.toFloat().coerceAtLeast(1f), 0f,
            Color.parseColor("#0EA5E9"), Color.parseColor("#22C55E"),
            Shader.TileMode.CLAMP
        )
    }

    private fun dp(v: Float): Float = v * resources.displayMetrics.density

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val w = resolveSize(dp(24f).toInt(), widthMeasureSpec)
        val h = resolveSize(dp(24f).toInt(), heightMeasureSpec)
        setMeasuredDimension(w, h)
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val w = width.toFloat()
        val h = height.toFloat()
        if (w <= 0f || h <= 0f) return
        val n = heights.size
        val gap = w * 0.11f
        val barW = (w - gap * (n - 1)) / n
        val radius = barW / 2f
        val mid = h / 2f
        paint.shader = shader
        for (i in 0 until n) {
            val bh = (h * heights[i]).coerceAtLeast(barW)
            val x = i * (barW + gap)
            val rect = RectF(x, mid - bh / 2f, x + barW, mid + bh / 2f)
            canvas.drawRoundRect(rect, radius, radius, paint)
        }
    }
}
