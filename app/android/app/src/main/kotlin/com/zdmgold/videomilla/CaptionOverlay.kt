package com.zdmgold.videomilla

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import android.text.Layout
import android.text.StaticLayout
import android.text.TextDirectionHeuristics
import android.text.TextPaint
import android.text.TextUtils
import androidx.media3.effect.BitmapOverlay
import kotlin.math.min

/**
 * Burned-in captions (blueprint F142). Each caption is drawn with the Android text layout, which shapes complex
 * scripts, onto a transparent bitmap the size of the frame, and Media3 lays that bitmap over the video. Between
 * captions a 1x1 transparent bitmap is returned. Styles: `bold`, `clean` (on a dark pill), `outline`.
 */
class CaptionOverlay(
    private val captions: List<Caption>,
    private val width: Int,
    private val height: Int,
    private val style: String,
    private val rtl: Boolean,
    private val baseTypeface: Typeface,
    private val startUs: Long,
) : BitmapOverlay() {
    private val empty: Bitmap = Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888)
    private var cachedIndex = -1
    private var cached: Bitmap = empty

    override fun getBitmap(presentationTimeUs: Long): Bitmap {
        val t = (presentationTimeUs - startUs) / 1000 // cue times count from the segment's own start
        val index = captions.indexOfFirst { t >= it.startMs && t < it.endMs }
        if (index < 0) return empty
        if (index != cachedIndex) {
            cached = draw(captions[index].text)
            cachedIndex = index
        }
        return cached
    }

    private fun paint(): TextPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
        textSize = min(width, height) * 0.06f
        typeface = Typeface.create(baseTypeface, Typeface.BOLD)
        color = Color.WHITE
    }

    private fun layoutFor(text: CharSequence, paint: TextPaint, maxWidth: Int): StaticLayout =
        StaticLayout.Builder.obtain(text, 0, text.length, paint, maxWidth)
            .setAlignment(Layout.Alignment.ALIGN_CENTER)
            .setTextDirection(if (rtl) TextDirectionHeuristics.RTL else TextDirectionHeuristics.FIRSTSTRONG_LTR)
            .setIncludePad(false)
            .setMaxLines(3)
            .setEllipsize(TextUtils.TruncateAt.END)
            .build()

    private fun draw(text: String): Bitmap {
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val maxWidth = (width * 0.86f).toInt()
        val fill = paint()
        val layout = layoutFor(text, fill, maxWidth)
        val left = (width - layout.width) / 2f
        val top = height * 0.86f - layout.height

        canvas.save()
        canvas.translate(left, top)
        when (style) {
            "clean" -> {
                val pad = fill.textSize * 0.4f
                val box = RectF(-pad, -pad * 0.6f, layout.width + pad, layout.height + pad * 0.6f)
                val bg = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.argb(160, 0, 0, 0) }
                canvas.drawRoundRect(box, pad, pad, bg)
                layout.draw(canvas)
            }
            "outline" -> {
                val stroke = paint().apply {
                    color = Color.BLACK
                    style = Paint.Style.STROKE
                    strokeWidth = textSize * 0.14f
                    strokeJoin = Paint.Join.ROUND
                }
                layoutFor(text, stroke, maxWidth).draw(canvas)
                layout.draw(canvas)
            }
            else -> {
                fill.setShadowLayer(fill.textSize * 0.12f, 0f, fill.textSize * 0.05f, Color.argb(220, 0, 0, 0))
                layoutFor(text, fill, maxWidth).draw(canvas)
            }
        }
        canvas.restore()
        return bitmap
    }

    companion object {
        /** The first font file that loads, or the system font. The system fonts fill any glyph it lacks. */
        fun loadTypeface(paths: List<String>): Typeface {
            for (p in paths) {
                try {
                    return Typeface.createFromFile(p)
                } catch (_: Exception) {
                    // try the next one
                }
            }
            return Typeface.DEFAULT
        }
    }
}
