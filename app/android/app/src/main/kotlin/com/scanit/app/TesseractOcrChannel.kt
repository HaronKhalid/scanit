package com.scanit.app

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.os.Handler
import android.os.Looper
import com.googlecode.tesseract.android.TessBaseAPI
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import kotlin.math.max

/**
 * Platform channel bridging Flutter [MethodChannel] (`com.scanit.app/ocr`) to
 * offline `tesseract4android` OCR on a dedicated background single-thread executor.
 */
class TesseractOcrChannel(
    context: Context,
) : MethodChannel.MethodCallHandler {

    private val appContext: Context = context.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())
    private val executor: ExecutorService = Executors.newSingleThreadExecutor()

    private var methodChannel: MethodChannel? = null
    private var tessBaseApi: TessBaseAPI? = null
    private var initializedLanguage: String? = null
    @Volatile
    private var isDisposed = false

    fun attach(flutterEngine: FlutterEngine) {
        methodChannel?.setMethodCallHandler(null)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME)
        channel.setMethodCallHandler(this)
        methodChannel = channel
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (isDisposed) {
            result.error("DISPOSED", "OCR channel has been disposed", null)
            return
        }

        when (call.method) {
            "initEngine" -> {
                val language = normalizeLanguage(call.argument<String>("language"))
                executor.execute {
                    try {
                        ensureTessdataCopied()
                        ensureEngineInitialized(language)
                        postSuccess(result, null)
                    } catch (e: Throwable) {
                        postError(result, "INIT_FAILED", e.message ?: "Failed to initialize OCR engine", null)
                    }
                }
            }

            "recognize" -> {
                val imagePath = call.argument<String>("imagePath")
                val language = normalizeLanguage(call.argument<String>("language"))
                if (imagePath.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "imagePath is required", null)
                    return
                }

                executor.execute {
                    try {
                        val payload = recognizeOnExecutor(imagePath, language)
                        postSuccess(result, payload)
                    } catch (e: Throwable) {
                        postError(result, "OCR_FAILED", e.message ?: "OCR recognition failed", null)
                    }
                }
            }

            "release" -> {
                executor.execute {
                    try {
                        releaseEngineOnExecutor()
                        postSuccess(result, null)
                    } catch (e: Throwable) {
                        postError(result, "RELEASE_FAILED", e.message ?: "Failed to release OCR engine", null)
                    }
                }
            }

            else -> result.notImplemented()
        }
    }

    fun dispose() {
        isDisposed = true
        methodChannel?.setMethodCallHandler(null)
        methodChannel = null
        executor.execute {
            releaseEngineOnExecutor()
        }
        executor.shutdown()
    }

    private fun recognizeOnExecutor(imagePath: String, language: String): Map<String, Any?> {
        val imageFile = File(imagePath)
        if (!imageFile.exists() || !imageFile.isFile) {
            throw IllegalArgumentException("Image file does not exist: $imagePath")
        }

        val startNanos = System.nanoTime()
        ensureTessdataCopied()
        val api = ensureEngineInitialized(language)

        var bitmap: Bitmap? = null
        try {
            bitmap = decodeScaledBitmap(imageFile.absolutePath, MAX_IMAGE_DIMENSION)
                ?: throw IllegalStateException("Unable to decode image bitmap: $imagePath")

            val width = bitmap.width
            val height = bitmap.height
            if (width <= 0 || height <= 0) {
                throw IllegalStateException("Decoded bitmap has invalid dimensions: ${width}x$height")
            }

            api.clear()
            api.setPageSegMode(TessBaseAPI.PageSegMode.PSM_AUTO)
            api.setImage(bitmap)

            val fullText = (api.utF8Text ?: "").trim()
            val words = extractWordBoxes(api, width, height)
            val durationMs = ((System.nanoTime() - startNanos) / 1_000_000L).toInt().coerceAtLeast(0)

            return mapOf(
                "language" to language,
                "fullText" to fullText,
                "words" to words,
                "durationMs" to durationMs,
            )
        } finally {
            bitmap?.recycle()
        }
    }

    private fun extractWordBoxes(
        api: TessBaseAPI,
        imageWidth: Int,
        imageHeight: Int,
    ): List<Map<String, Any>> {
        val words = ArrayList<Map<String, Any>>()
        val iterator = api.resultIterator ?: return words
        val level = TessBaseAPI.PageIteratorLevel.RIL_WORD
        try {
            iterator.begin()
            while (!iterator.isAtBeginningOf(level)) {
                if (!iterator.next(level)) {
                    return words
                }
            }

            val invW = 1.0 / imageWidth.toDouble()
            val invH = 1.0 / imageHeight.toDouble()

            do {
                if (!iterator.isAtBeginningOf(level)) {
                    continue
                }
                val rawText = iterator.getUTF8Text(level) ?: continue
                val wordText = rawText.trim()
                if (wordText.isEmpty()) {
                    continue
                }
                val box = iterator.getBoundingBox(level) ?: continue
                if (box.size < 4) {
                    continue
                }

                val left = (box[0] * invW).coerceIn(0.0, 1.0)
                val top = (box[1] * invH).coerceIn(0.0, 1.0)
                val right = (box[2] * invW).coerceIn(left, 1.0)
                val bottom = (box[3] * invH).coerceIn(top, 1.0)
                val confidence = iterator.confidence(level).toDouble().coerceIn(0.0, 100.0)

                words.add(
                    mapOf(
                        "text" to wordText,
                        "left" to left,
                        "top" to top,
                        "right" to right,
                        "bottom" to bottom,
                        "confidence" to confidence,
                        "isRtl" to containsArabicOrUrdu(wordText),
                    ),
                )
            } while (iterator.next(level))
        } finally {
            iterator.delete()
        }
        return words
    }

    private fun ensureTessdataCopied() {
        val tessdataDir = File(appContext.filesDir, TESSDATA_DIR_NAME)
        if (!tessdataDir.exists() && !tessdataDir.mkdirs()) {
            throw IllegalStateException("Failed to create tessdata directory: ${tessdataDir.absolutePath}")
        }

        val expectedStamp = buildVersionStamp()
        val stampFile = File(tessdataDir, STAMP_FILE_NAME)
        val hasValidStamp = stampFile.exists() &&
            runCatching { stampFile.readText() == expectedStamp }.getOrDefault(false)

        val allAssetsPresent = TESSDATA_FILES.all { fileName ->
            val f = File(tessdataDir, fileName)
            f.exists() && f.length() > 0L
        }

        if (hasValidStamp && allAssetsPresent) {
            return
        }

        val flutterLoader = FlutterInjector.instance().flutterLoader()
        val buffer = ByteArray(16 * 1024)
        for (fileName in TESSDATA_FILES) {
            val target = File(tessdataDir, fileName)
            val tmp = File(tessdataDir, "$fileName.tmp")
            val assetKey = flutterLoader.getLookupKeyForAsset("$ASSET_TESSDATA_PREFIX/$fileName")
            appContext.assets.open(assetKey).use { input ->
                FileOutputStream(tmp).use { output ->
                    while (true) {
                        val read = input.read(buffer)
                        if (read <= 0) break
                        output.write(buffer, 0, read)
                    }
                    output.fd.sync()
                }
            }
            if (target.exists() && !target.delete()) {
                throw IllegalStateException("Failed to replace existing tessdata file: ${target.absolutePath}")
            }
            if (!tmp.renameTo(target)) {
                throw IllegalStateException("Failed to rename tessdata temp file to ${target.absolutePath}")
            }
        }

        val tmpStamp = File(tessdataDir, "$STAMP_FILE_NAME.tmp")
        tmpStamp.writeText(expectedStamp)
        if (stampFile.exists()) {
            stampFile.delete()
        }
        tmpStamp.renameTo(stampFile)
    }

    private fun ensureEngineInitialized(language: String): TessBaseAPI {
        val current = tessBaseApi
        if (current != null && initializedLanguage == language) {
            return current
        }

        releaseEngineOnExecutor()

        val api = TessBaseAPI()
        val dataPath = appContext.filesDir.absolutePath
        val ok = api.init(dataPath, language)
        if (!ok) {
            api.recycle()
            throw IllegalStateException("TessBaseAPI.init failed for language '$language' at '$dataPath'")
        }
        api.setPageSegMode(TessBaseAPI.PageSegMode.PSM_AUTO)
        tessBaseApi = api
        initializedLanguage = language
        return api
    }

    private fun releaseEngineOnExecutor() {
        val current = tessBaseApi
        tessBaseApi = null
        initializedLanguage = null
        current?.recycle()
    }

    private fun decodeScaledBitmap(path: String, maxDimension: Int): Bitmap? {
        val boundsOptions = BitmapFactory.Options().apply {
            inJustDecodeBounds = true
        }
        BitmapFactory.decodeFile(path, boundsOptions)

        val rawWidth = boundsOptions.outWidth
        val rawHeight = boundsOptions.outHeight
        if (rawWidth <= 0 || rawHeight <= 0) {
            return null
        }

        var sampleSize = 1
        var scaledMax = max(rawWidth, rawHeight)
        while (scaledMax > maxDimension) {
            sampleSize *= 2
            scaledMax /= 2
        }

        val decodeOptions = BitmapFactory.Options().apply {
            inSampleSize = sampleSize
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        val decoded = BitmapFactory.decodeFile(path, decodeOptions) ?: return null
        return applyExifOrientationIfNeeded(path, decoded)
    }

    private fun applyExifOrientationIfNeeded(path: String, bitmap: Bitmap): Bitmap {
        val orientation = runCatching {
            ExifInterface(path).getAttributeInt(
                ExifInterface.TAG_ORIENTATION,
                ExifInterface.ORIENTATION_NORMAL,
            )
        }.getOrDefault(ExifInterface.ORIENTATION_NORMAL)

        val degrees = when (orientation) {
            ExifInterface.ORIENTATION_ROTATE_90 -> 90f
            ExifInterface.ORIENTATION_ROTATE_180 -> 180f
            ExifInterface.ORIENTATION_ROTATE_270 -> 270f
            else -> 0f
        }
        if (degrees == 0f) {
            return bitmap
        }

        val matrix = Matrix().apply { postRotate(degrees) }
        val rotated = Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
        if (rotated !== bitmap) {
            bitmap.recycle()
        }
        return rotated
    }

    private fun buildVersionStamp(): String {
        val versionCode = runCatching {
            @Suppress("DEPRECATION")
            val pkgInfo = appContext.packageManager.getPackageInfo(appContext.packageName, 0)
            if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.P) {
                pkgInfo.longVersionCode
            } else {
                @Suppress("DEPRECATION")
                pkgInfo.versionCode.toLong()
            }
        }.getOrDefault(1L)
        return "v${versionCode}_${TESSDATA_FILES.joinToString(",")}"
    }

    private fun normalizeLanguage(language: String?): String {
        return when (language?.trim()) {
            "urd" -> "urd"
            "eng+urd" -> "eng+urd"
            else -> "eng"
        }
    }

    private fun containsArabicOrUrdu(text: String): Boolean {
        for (i in text.indices) {
            val code = text[i].code
            if ((code in 0x0600..0x06FF) ||
                (code in 0x0750..0x077F) ||
                (code in 0x08A0..0x08FF) ||
                (code in 0xFB50..0xFDFF) ||
                (code in 0xFE70..0xFEFF)
            ) {
                return true
            }
        }
        return false
    }

    private fun postSuccess(result: MethodChannel.Result, value: Any?) {
        mainHandler.post {
            result.success(value)
        }
    }

    private fun postError(
        result: MethodChannel.Result,
        code: String,
        message: String?,
        details: Any?,
    ) {
        mainHandler.post {
            result.error(code, message, details)
        }
    }

    companion object {
        const val CHANNEL_NAME = "com.scanit.app/ocr"
        private const val TESSDATA_DIR_NAME = "tessdata"
        private const val ASSET_TESSDATA_PREFIX = "assets/tessdata"
        private const val STAMP_FILE_NAME = ".tessdata_stamp"
        private const val MAX_IMAGE_DIMENSION = 3000
        private val TESSDATA_FILES = listOf("eng.traineddata", "urd.traineddata")

        fun registerWith(flutterEngine: FlutterEngine, context: Context): TesseractOcrChannel {
            val channel = TesseractOcrChannel(context)
            channel.attach(flutterEngine)
            return channel
        }
    }
}
