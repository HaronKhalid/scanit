package com.scanit.app

import android.content.ContentValues
import android.content.Context
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Platform channel bridging Flutter [MethodChannel] (`com.scanit.app/exports`)
 * to Android's scoped-storage `MediaStore.Downloads` API (Android 10+ / API 29+)
 * so exported PDF and DOCX files appear in `Downloads/ScanIt` without requiring
 * legacy `WRITE_EXTERNAL_STORAGE`.
 */
class PublicExportChannel(
    context: Context,
) : MethodChannel.MethodCallHandler {

    private val appContext: Context = context.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())
    private val executor: ExecutorService = Executors.newSingleThreadExecutor()

    private var methodChannel: MethodChannel? = null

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
            result.error("DISPOSED", "Export channel has been disposed", null)
            return
        }

        when (call.method) {
            "saveToDownloads" -> {
                val sourcePath = call.argument<String>("sourcePath")
                val fileName = call.argument<String>("fileName")
                val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"
                if (sourcePath.isNullOrBlank() || fileName.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "sourcePath and fileName are required", null)
                    return
                }
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                    result.error(
                        "UNSUPPORTED_API",
                        "MediaStore.Downloads requires Android 10 (API 29) or higher",
                        null,
                    )
                    return
                }

                executor.execute {
                    try {
                        val payload = saveToMediaStoreDownloads(sourcePath, fileName, mimeType)
                        postSuccess(result, payload)
                    } catch (e: Throwable) {
                        postError(
                            result,
                            "EXPORT_FAILED",
                            e.message ?: "Failed to save file to Downloads",
                            null,
                        )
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
        executor.shutdown()
    }

    private fun saveToMediaStoreDownloads(
        sourcePath: String,
        fileName: String,
        mimeType: String,
    ): Map<String, String> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            throw IllegalStateException("MediaStore.Downloads requires API 29+")
        }

        val sourceFile = File(sourcePath)
        if (!sourceFile.exists() || !sourceFile.isFile) {
            throw IllegalArgumentException("Source file does not exist: $sourcePath")
        }

        val resolver = appContext.contentResolver
        val relativePath = Environment.DIRECTORY_DOWNLOADS + File.separator + SUBFOLDER_NAME
        val values = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, fileName)
            put(MediaStore.Downloads.MIME_TYPE, mimeType)
            put(MediaStore.Downloads.RELATIVE_PATH, relativePath)
            put(MediaStore.Downloads.IS_PENDING, 1)
        }

        val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
            ?: throw IllegalStateException("MediaStore insert returned null")

        try {
            val outStream = resolver.openOutputStream(uri)
                ?: throw IllegalStateException("Failed to open output stream for $uri")
            outStream.use { output ->
                FileInputStream(sourceFile).use { input ->
                    input.copyTo(output, BUFFER_SIZE)
                    output.flush()
                }
            }

            val publishValues = ContentValues().apply {
                put(MediaStore.Downloads.IS_PENDING, 0)
            }
            resolver.update(uri, publishValues, null, null)

            return mapOf(
                "displayPath" to "Downloads/$SUBFOLDER_NAME/$fileName",
                "uri" to uri.toString(),
            )
        } catch (t: Throwable) {
            runCatching { resolver.delete(uri, null, null) }
            throw t
        }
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
        const val CHANNEL_NAME = "com.scanit.app/exports"
        private const val SUBFOLDER_NAME = "ScanIt"
        private const val BUFFER_SIZE = 16 * 1024

        fun registerWith(flutterEngine: FlutterEngine, context: Context): PublicExportChannel {
            val channel = PublicExportChannel(context)
            channel.attach(flutterEngine)
            return channel
        }
    }
}
