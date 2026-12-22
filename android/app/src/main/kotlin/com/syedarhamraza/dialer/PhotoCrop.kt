package com.syedarhamraza.dialer

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapRegionDecoder
import android.graphics.Canvas
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Rect
import android.net.Uri
import java.io.ByteArrayOutputStream
import kotlin.math.roundToInt

/** Move and scale's photo work: the large copy it edits, and the framed part cut out of it. Slow: never on the main thread. */
object PhotoCrop {
    /** 80 MB decoded: 12, 16, 48 and 64 MP photos keep at least 12 MP. */
    private const val MAX_PIXELS = 20_000_000L

    /** The smallest whole step down that brings a [width] x [height] photo under [MAX_PIXELS]. */
    fun sourceSample(width: Int, height: Int): Int {
        var sample = 1
        while ((width / sample).toLong() * (height / sample) > MAX_PIXELS) sample++
        return sample
    }

    /** The largest power of two that still leaves [from] px at least [to] px long. */
    fun regionSample(from: Int, to: Int): Int {
        var sample = 1
        while (from / (sample * 2) >= to) sample *= 2
        return sample
    }

    /** [uri] as an upright JPEG (ImageDecoder applies the EXIF orientation), sampled down while decoding if it's huge. */
    fun source(context: Context, uri: Uri): ByteArray {
        val bitmap = ImageDecoder.decodeBitmap(ImageDecoder.createSource(context.contentResolver, uri)) { decoder, info, _ ->
            decoder.setTargetSampleSize(sourceSample(info.size.width, info.size.height))
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
        }
        // Freed at once: Flutter decodes its own copy next.
        return jpeg(bitmap, 95).also { bitmap.recycle() }
    }

    /**
     * The part of [photo] (a JPEG from [source] or the camera) between the given fractions of its
     * sides, turned [turns] quarter turns clockwise and scaled to [width] x [height]. Only that part
     * is decoded.
     */
    fun crop(
        photo: ByteArray, left: Double, top: Double, right: Double, bottom: Double,
        turns: Int, width: Int, height: Int,
    ): ByteArray {
        @Suppress("DEPRECATION") // the one without isShareable is API 31+
        val decoder = BitmapRegionDecoder.newInstance(photo, 0, photo.size, false)!!
        val part = try {
            val region = Rect(
                (left * decoder.width).roundToInt().coerceIn(0, decoder.width - 1),
                (top * decoder.height).roundToInt().coerceIn(0, decoder.height - 1),
                (right * decoder.width).roundToInt().coerceIn(1, decoder.width),
                (bottom * decoder.height).roundToInt().coerceIn(1, decoder.height),
            )
            decoder.decodeRegion(region, BitmapFactory.Options().apply {
                inSampleSize = regionSample(maxOf(region.width(), region.height()), maxOf(width, height))
            })!!
        } finally {
            decoder.recycle()
        }
        val sideways = turns % 2 != 0
        val matrix = Matrix().apply {
            postTranslate(-part.width / 2f, -part.height / 2f)
            postRotate(90f * turns)
            postScale(
                width.toFloat() / if (sideways) part.height else part.width,
                height.toFloat() / if (sideways) part.width else part.height,
            )
            postTranslate(width / 2f, height / 2f)
        }
        val out = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        Canvas(out).drawBitmap(part, matrix, Paint(Paint.FILTER_BITMAP_FLAG))
        part.recycle()
        return jpeg(out, 92).also { out.recycle() }
    }

    fun jpeg(bitmap: Bitmap, quality: Int): ByteArray = ByteArrayOutputStream().use {
        check(bitmap.compress(Bitmap.CompressFormat.JPEG, quality, it)) { "Couldn't encode the photo" }
        it.toByteArray()
    }
}
