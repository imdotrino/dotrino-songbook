package com.dotrino.songbook

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import android.view.View
import android.view.ViewGroup

/** Children in rows that wrap, each row aligned at the bottom (the PWA's `.pair`: flex-wrap, align-items: flex-end). */
class FlowLayout(context: Context) : ViewGroup(context) {
    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val maxW = MeasureSpec.getSize(widthMeasureSpec) - paddingLeft - paddingRight
        var x = 0; var rowH = 0; var h = 0; var widest = 0
        for (i in 0 until childCount) {
            val c = getChildAt(i)
            c.measure(MeasureSpec.makeMeasureSpec(maxW, MeasureSpec.AT_MOST), MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED))
            if (x > 0 && x + c.measuredWidth > maxW) { h += rowH; x = 0; rowH = 0 }
            x += c.measuredWidth; rowH = maxOf(rowH, c.measuredHeight); widest = maxOf(widest, x)
        }
        h += rowH
        val w = if (MeasureSpec.getMode(widthMeasureSpec) == MeasureSpec.UNSPECIFIED) widest else maxW
        setMeasuredDimension(w + paddingLeft + paddingRight, h + paddingTop + paddingBottom)
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        val maxW = r - l - paddingLeft - paddingRight
        var start = 0
        var y = paddingTop
        while (start < childCount) {
            var end = start; var x = 0; var rowH = 0
            while (end < childCount) {
                val c = getChildAt(end)
                if (end > start && x + c.measuredWidth > maxW) break
                x += c.measuredWidth; rowH = maxOf(rowH, c.measuredHeight); end++
            }
            x = paddingLeft
            for (i in start until end) {
                val c = getChildAt(i)
                val top = y + rowH - c.measuredHeight
                c.layout(x, top, x + c.measuredWidth, top + c.measuredHeight)
                x += c.measuredWidth
            }
            y += rowH; start = end
        }
    }
}

/**
 * The diagram of a chord on one instrument (the PWA's ChordDiagram.vue), showing the variant
 * `variant` of [options] (the user's own grip, if any, first, with an accent border). A tap calls
 * [onSelect]; [selected] draws it outlined (its variants are open).
 */
class ChordDiagramView(
    context: Context, val chord: String, val instrument: String, grips: List<Grip>, private val scale: Float = 1f,
    variant: Int = 0, private val selected: Boolean = false, onSelect: (() -> Unit)? = null,
) : View(context) {
    private val own: Voicing? = ownGrip(chord, instrument, grips)
    private val options: List<Voicing> = options(chord, instrument, grips)
    private val index = if (options.isEmpty()) 0 else variant.mod(options.size)
    private val d = resources.displayMetrics.density * scale
    private val strings = Voicings.INSTRUMENTS[instrument]?.tuning?.size ?: 6
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val text = context.getColor(R.color.n_text)
    private val muted = context.getColor(R.color.n_muted)
    private val line = context.getColor(R.color.n_line2)
    private val accent = context.getColor(R.color.n_accent)
    private val card = context.getColor(R.color.n_card)

    init {
        contentDescription = chord
        tag = "chord-diagram:$chord"
        isClickable = true
        if (onSelect != null) setOnClickListener { onSelect() } else isClickable = false
    }

    val isOwn get() = own != null && index == 0

    private val gx = 14f; private val gy = 16f; private val left = 14f; private val top = 22f; private val frets = 5
    private val nameH = 20f; private val pad = 6f

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val w = (left * 2 + (strings - 1) * gx + pad * 2)
        val h = (nameH + top + frets * gy + 8 + pad * 2)
        setMeasuredDimension((w * d).toInt(), (h * d).toInt())
    }

    override fun onDraw(c: Canvas) {
        val w = width.toFloat(); val h = height.toFloat()
        paint.style = Paint.Style.FILL; paint.color = card
        c.drawRoundRect(RectF(d, d, w - d, h - d), 12 * d, 12 * d, paint)
        paint.style = Paint.Style.STROKE; paint.strokeWidth = d; paint.color = if (isOwn || selected) accent else context.getColor(R.color.n_line)
        if (selected) paint.strokeWidth = 2.5f * d
        c.drawRoundRect(RectF(d, d, w - d, h - d), 12 * d, 12 * d, paint)
        paint.strokeWidth = d

        paint.style = Paint.Style.FILL; paint.color = accent; paint.textAlign = Paint.Align.CENTER
        paint.typeface = Typeface.DEFAULT_BOLD; paint.textSize = 15 * d
        c.drawText(chord, w / 2, (pad + 15) * d, paint)
        paint.typeface = Typeface.DEFAULT

        val v = options.getOrNull(index)
        val ox = pad * d; val oy = (pad + nameH) * d
        fun sx(i: Int) = ox + (left + i * gx) * d
        if (v == null) {
            paint.color = muted; paint.textSize = 11 * d
            c.drawText(I18n.t("song.noShape"), w / 2, oy + (top + 30) * d, paint)
            return
        }
        fun fy(f: Int) = oy + (top + (f - v.base + 0.5f) * gy) * d
        val topY = oy + top * d
        paint.style = Paint.Style.STROKE
        if (v.base == 1) { paint.color = text; paint.strokeWidth = 4 * d; c.drawLine(sx(0), topY, sx(strings - 1), topY, paint) }
        else { paint.style = Paint.Style.FILL; paint.color = muted; paint.textSize = 10 * d; paint.textAlign = Paint.Align.LEFT; c.drawText(v.base.toString(), ox + 2 * d, topY + gy * 0.7f * d, paint); paint.textAlign = Paint.Align.CENTER; paint.style = Paint.Style.STROKE }
        paint.strokeWidth = d; paint.color = line
        for (f in 0..frets) c.drawLine(sx(0), topY + f * gy * d, sx(strings - 1), topY + f * gy * d, paint)
        paint.color = muted
        for (s in 0 until strings) c.drawLine(sx(s), topY, sx(s), topY + frets * gy * d, paint)
        paint.style = Paint.Style.FILL; paint.color = text
        v.barre?.let { b ->
            val first = v.frets.indexOfFirst { it == b }
            if (first >= 0) c.drawRoundRect(RectF(sx(first) - 5 * d, fy(b) - 5 * d, sx(v.frets.size - 1) + 5 * d, fy(b) + 5 * d), 5 * d, 5 * d, paint)
        }
        v.frets.forEachIndexed { i, f ->
            when (f) {
                null -> { paint.color = muted; paint.textSize = 11 * d; c.drawText("×", sx(i), topY - 6 * d, paint); paint.color = text }
                0 -> { paint.style = Paint.Style.STROKE; paint.strokeWidth = 1.4f * d; c.drawCircle(sx(i), topY - 9 * d, 3.5f * d, paint); paint.style = Paint.Style.FILL }
                else -> c.drawCircle(sx(i), fy(f), 5 * d, paint)
            }
        }
    }

    companion object {
        /** The variants of a chord on an instrument: the own grip first (`optionsFor` in the PWA). */
        fun options(chord: String, instrument: String, grips: List<Grip>): List<Voicing> =
            listOfNotNull(ownGrip(chord, instrument, grips)) + Voicings.forChord(chord, instrument)

        private fun same(q: String) = if (q == "7M" || q == "7+") "maj7" else q

        /** The user's own grip for this chord and instrument (only grips of that many strings). */
        fun ownGrip(name: String, instrument: String, grips: List<Grip>): Voicing? {
            val c = Chords.parse(name) ?: return null
            val n = Voicings.INSTRUMENTS[instrument]?.tuning?.size ?: return null
            val g = grips.firstOrNull { it.root == c.root && it.bass == (c.bass ?: c.root) && same(it.quality) == same(c.quality) && it.frets.size == n } ?: return null
            val frets = g.frets.map { if (it < 0) null else it }
            val pressed = frets.filterNotNull().filter { it > 0 }
            val max = pressed.maxOrNull() ?: 0
            val min = pressed.minOrNull() ?: 0
            return Voicing(frets, if (max <= 4) 1 else min, null)
        }
    }
}
