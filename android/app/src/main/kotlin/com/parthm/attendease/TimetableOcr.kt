package com.parthm.attendease

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.pdf.PdfRenderer
import android.media.ExifInterface
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/**
 * Reads the words off a timetable the student uploads, on the phone itself.
 *
 * Dart gets every word with its box and puts the table back together
 * (lib/services/timetable_photo_reader.dart). A PDF is drawn to an image first,
 * so a scan and a typed one are read the same way.
 */
class TimetableOcr(private val context: Context) {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val recognizer by lazy {
        TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
    }

    fun attach(messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            if (call.method != "readWords") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val bytes = call.argument<ByteArray>("bytes")
            val turn = call.argument<Int>("turn") ?: 0
            if (bytes == null) {
                result.error("bad_args", "bytes is required", null)
                return@setMethodCallHandler
            }
            worker.execute {
                try {
                    val pages = pages(bytes).map { words(turned(it, turn)) }
                    main.post { result.success(pages) }
                } catch (error: Throwable) {
                    // OutOfMemoryError included: a huge photo should end in a
                    // message, not a crash.
                    main.post { result.error("read_failed", error.javaClass.simpleName, null) }
                }
            }
        }
    }

    fun close() {
        worker.shutdown()
    }

    private fun pages(bytes: ByteArray): List<Bitmap> {
        val isPdf = bytes.size > 4 && String(bytes, 0, 4, Charsets.US_ASCII) == "%PDF"
        return if (isPdf) pdfPages(bytes) else listOf(photo(bytes))
    }

    private fun photo(bytes: ByteArray): Bitmap {
        val size = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, size)
        val longest = maxOf(size.outWidth, size.outHeight)
        require(longest > 0) { "not an image" }
        var sample = 1
        while (longest / (sample * 2) >= MAX_SIDE) sample *= 2
        val decoded = BitmapFactory.decodeByteArray(
            bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = sample },
        ) ?: throw IllegalArgumentException("not an image")
        val degrees = when (
            ExifInterface(bytes.inputStream())
                .getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
        ) {
            ExifInterface.ORIENTATION_ROTATE_90 -> 90
            ExifInterface.ORIENTATION_ROTATE_180 -> 180
            ExifInterface.ORIENTATION_ROTATE_270 -> 270
            else -> 0
        }
        // Text shrunk by a chat app reads better drawn larger.
        val scale = if (longest < MIN_SIDE) MIN_SIDE.toFloat() / longest else 1f
        return turned(decoded, degrees, scale)
    }

    private fun pdfPages(bytes: ByteArray): List<Bitmap> {
        val file = File.createTempFile("timetable", ".pdf", context.cacheDir)
        try {
            file.writeBytes(bytes)
            ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY).use { fd ->
                PdfRenderer(fd).use { pdf ->
                    return (0 until minOf(pdf.pageCount, MAX_PAGES)).map { index ->
                        pdf.openPage(index).use { page ->
                            val scale = PDF_SIDE.toFloat() / maxOf(page.width, page.height)
                            Bitmap.createBitmap(
                                (page.width * scale).toInt(),
                                (page.height * scale).toInt(),
                                Bitmap.Config.ARGB_8888,
                            ).also {
                                it.eraseColor(Color.WHITE)
                                page.render(it, null, null, PdfRenderer.Page.RENDER_MODE_FOR_PRINT)
                            }
                        }
                    }
                }
            }
        } finally {
            file.delete()
        }
    }

    private fun turned(image: Bitmap, degrees: Int, scale: Float = 1f): Bitmap {
        if (degrees == 0 && scale == 1f) return image
        val matrix = Matrix().apply {
            postScale(scale, scale)
            postRotate(degrees.toFloat())
        }
        return Bitmap.createBitmap(image, 0, 0, image.width, image.height, matrix, true)
    }

    private fun words(image: Bitmap): List<Map<String, Any>> {
        val text = Tasks.await(recognizer.process(InputImage.fromBitmap(image, 0)))
        return text.textBlocks.flatMap { it.lines }.flatMap { it.elements }.mapNotNull { word ->
            val box = word.boundingBox ?: return@mapNotNull null
            mapOf(
                "t" to word.text,
                "l" to box.left,
                "u" to box.top,
                "r" to box.right,
                "d" to box.bottom,
            )
        }
    }

    private companion object {
        const val CHANNEL = "com.parthm.attendease/timetable_ocr"
        const val MAX_SIDE = 2400
        const val MIN_SIDE = 1600
        const val PDF_SIDE = 2200
        const val MAX_PAGES = 3
    }
}
