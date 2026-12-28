package io.verqis.client

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.RectF
import android.util.LruCache
import androidx.core.graphics.createBitmap
import io.verqis.client.util.Log
import java.io.IOException

private const val TAG = "WidgetFlags"

/** The flags the app draws, inside the APK as Flutter packs its assets. */
private const val FLAGS = "flutter_assets/assets/flags"

private const val CORNER_SHARE = 0.18f
private const val CACHED = 16

private val countryCode = Regex("^[a-z]{2}$")

/**
 * One bitmap per country for the life of the process: the launcher's views share a bitmap they meet twice,
 * so the six sizes of one widget carry each flag once.
 */
private val flags = object : LruCache<String, Bitmap>(CACHED) {}

/** Null for a code no flag is drawn for. A launcher cannot clip a view to a shape before Android 12, so the corners are cut here. */
fun Context.widgetFlag(code: String): Bitmap? {
    if (!countryCode.matches(code)) return null
    flags.get(code)?.let { return it }
    val read = try {
        assets.open("$FLAGS/$code.png").use(BitmapFactory::decodeStream)
    } catch (e: IOException) {
        Log.w(TAG, "No flag for the country: ${e.javaClass.simpleName}")
        null
    } ?: return null
    return rounded(read).also { flags.put(code, it) }
}

private fun rounded(source: Bitmap): Bitmap {
    val out = createBitmap(source.width, source.height)
    val canvas = Canvas(out)
    val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    val radius = minOf(source.width, source.height) * CORNER_SHARE
    canvas.drawRoundRect(RectF(0f, 0f, source.width.toFloat(), source.height.toFloat()), radius, radius, paint)
    paint.xfermode = PorterDuffXfermode(PorterDuff.Mode.SRC_IN)
    canvas.drawBitmap(source, 0f, 0f, paint)
    return out
}
