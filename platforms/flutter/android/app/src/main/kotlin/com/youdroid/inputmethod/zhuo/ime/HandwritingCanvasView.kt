package com.youdroid.inputmethod.zhuo.ime

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.DashPathEffect
import android.graphics.Paint
import android.graphics.Path
import android.util.TypedValue
import android.view.MotionEvent
import android.view.View
import kotlin.math.hypot

/** Touch handwriting canvas with dashed 米字格 guides and smooth quadratic Bezier ink. */
class HandwritingCanvasView(context: Context) : View(context) {
    data class PointF2(val x: Float, val y: Float)

    var onStrokeBegan: (() -> Unit)? = null
    var onStrokesChanged: ((List<List<PointF2>>) -> Unit)? = null

    private val strokes = ArrayList<ArrayList<PointF2>>()
    private var activeStroke: ArrayList<PointF2>? = null

    private val inkPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.parseColor("#141820")
        style = Paint.Style.STROKE
        strokeCap = Paint.Cap.ROUND
        strokeJoin = Paint.Join.ROUND
        strokeWidth = dp(5f)
    }

    private val dotPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.parseColor("#141820")
        style = Paint.Style.FILL
    }

    private val guidePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.argb(55, 100, 116, 139)
        style = Paint.Style.STROKE
        strokeWidth = dp(0.9f)
        pathEffect = DashPathEffect(floatArrayOf(dp(5f), dp(5f)), 0f)
    }

    private val hintPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.argb(120, 100, 116, 139)
        textAlign = Paint.Align.CENTER
        textSize = sp(13f)
    }

    var placeholderText: String = "手写区 · 支持连笔/叠写"
        set(value) {
            field = value
            invalidate()
        }

    fun applyStyle(inkColor: Int, strokeWidthDp: Float, textHintColor: Int) {
        inkPaint.color = inkColor
        dotPaint.color = inkColor
        inkPaint.strokeWidth = dp(strokeWidthDp)
        guidePaint.color = Color.argb(52, Color.red(textHintColor), Color.green(textHintColor), Color.blue(textHintColor))
        hintPaint.color = Color.argb(135, Color.red(textHintColor), Color.green(textHintColor), Color.blue(textHintColor))
        invalidate()
    }

    fun hasVisibleStrokes(): Boolean = strokes.isNotEmpty() || activeStroke != null

    fun undoLastStroke(): Boolean {
        if (strokes.isEmpty()) return false
        strokes.removeAt(strokes.size - 1)
        invalidate()
        onStrokesChanged?.invoke(strokes)
        return true
    }

    fun clearStrokes(notify: Boolean = false) {
        strokes.clear()
        activeStroke = null
        invalidate()
        if (notify) {
            onStrokesChanged?.invoke(strokes)
        }
    }

    override fun onTouchEvent(event: MotionEvent): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                parent?.requestDisallowInterceptTouchEvent(true)
                onStrokeBegan?.invoke()
                val list = ArrayList<PointF2>()
                list.add(PointF2(event.x, event.y))
                activeStroke = list
                invalidate()
                return true
            }
            MotionEvent.ACTION_MOVE -> {
                val cur = activeStroke ?: return true
                val prev = cur.lastOrNull()
                if (prev == null || hypot((event.x - prev.x).toDouble(), (event.y - prev.y).toDouble()) >= 2.0) {
                    cur.add(PointF2(event.x, event.y))
                    invalidate()
                }
                return true
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                val cur = activeStroke
                activeStroke = null
                if (cur != null && cur.isNotEmpty()) {
                    strokes.add(cur)
                    invalidate()
                    onStrokesChanged?.invoke(strokes)
                }
                return true
            }
        }
        return super.onTouchEvent(event)
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val w = width.toFloat()
        val h = height.toFloat()
        if (w <= 0f || h <= 0f) return

        // 米字格 guides
        canvas.drawLine(0f, h * 0.5f, w, h * 0.5f, guidePaint)
        canvas.drawLine(w * 0.5f, 0f, w * 0.5f, h, guidePaint)
        canvas.drawLine(0f, 0f, w, h, guidePaint)
        canvas.drawLine(w, 0f, 0f, h, guidePaint)

        if (!hasVisibleStrokes()) {
            val fm = hintPaint.fontMetrics
            val cy = h * 0.5f - (fm.ascent + fm.descent) * 0.5f
            canvas.drawText(placeholderText, w * 0.5f, cy, hintPaint)
        }

        for (st in strokes) {
            drawStroke(canvas, st)
        }
        activeStroke?.let { drawStroke(canvas, it) }
    }

    private fun drawStroke(canvas: Canvas, pts: List<PointF2>) {
        if (pts.isEmpty()) return
        if (pts.size == 1) {
            canvas.drawCircle(pts[0].x, pts[0].y, inkPaint.strokeWidth * 0.55f, dotPaint)
            return
        }
        val path = Path()
        path.moveTo(pts[0].x, pts[0].y)
        for (i in 1 until pts.size - 1) {
            val p0 = pts[i]
            val p1 = pts[i + 1]
            path.quadTo(p0.x, p0.y, (p0.x + p1.x) * 0.5f, (p0.y + p1.y) * 0.5f)
        }
        val last = pts.last()
        path.lineTo(last.x, last.y)
        canvas.drawPath(path, inkPaint)
    }

    private fun dp(value: Float): Float = TypedValue.applyDimension(
        TypedValue.COMPLEX_UNIT_DIP, value, resources.displayMetrics
    )

    private fun sp(value: Float): Float = TypedValue.applyDimension(
        TypedValue.COMPLEX_UNIT_SP, value, resources.displayMetrics
    )
}
