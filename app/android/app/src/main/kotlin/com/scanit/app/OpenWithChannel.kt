package com.scanit.app

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/**
 * Hands files opened with / shared to ScanIt over to Dart. Incoming
 * content:// URIs are copied into the app cache so Dart can read them with
 * plain file APIs. No network or storage permissions are needed.
 */
class OpenWithChannel private constructor(
    private val context: Context,
    private val channel: MethodChannel,
) {
    private val executor = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var pendingInitial: Intent? = null
    private var initialConsumed = false

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialFile" -> {
                    val intent = pendingInitial
                    pendingInitial = null
                    initialConsumed = true
                    if (intent == null) {
                        result.success(null)
                    } else {
                        copyAsync(intent) { path -> result.success(path) }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    fun setInitialIntent(intent: Intent?) {
        if (!initialConsumed && intent != null && uriOf(intent) != null) {
            pendingInitial = intent
        }
    }

    fun onNewIntent(intent: Intent) {
        if (uriOf(intent) == null) return
        if (!initialConsumed) {
            pendingInitial = intent
            return
        }
        copyAsync(intent) { path ->
            if (path != null) channel.invokeMethod("openFile", path)
        }
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        executor.shutdown()
    }

    private fun copyAsync(intent: Intent, done: (String?) -> Unit) {
        val uri = uriOf(intent)
        if (uri == null) {
            done(null)
            return
        }
        executor.execute {
            val path = try {
                copyToCache(uri, intent.type)
            } catch (_: Exception) {
                null
            }
            main.post { done(path) }
        }
    }

    private fun copyToCache(uri: Uri, mime: String?): String? {
        if (uri.scheme == "file") {
            val p = uri.path ?: return null
            return if (File(p).canRead()) p else null
        }
        val dir = File(context.cacheDir, "open_with").apply { mkdirs() }
        // Keep the cache small: remove files from earlier sessions.
        dir.listFiles()?.forEach { f ->
            if (System.currentTimeMillis() - f.lastModified() > 24L * 3600 * 1000) f.delete()
        }
        val name = sanitize(displayName(uri) ?: "document${extensionFor(mime)}")
        val target = File(dir, name)
        context.contentResolver.openInputStream(uri)?.use { input ->
            target.outputStream().use { output -> input.copyTo(output) }
        } ?: return null
        return target.absolutePath
    }

    private fun displayName(uri: Uri): String? {
        return try {
            context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { c -> if (c.moveToFirst()) c.getString(0) else null }
        } catch (_: Exception) {
            null
        } ?: uri.lastPathSegment?.substringAfterLast('/')
    }

    private fun sanitize(name: String): String {
        val cleaned = name.replace(Regex("[\\\\/:*?\"<>|\\u0000-\\u001f]"), "_").trim()
        return cleaned.ifEmpty { "document" }.take(120)
    }

    private fun extensionFor(mime: String?): String = when (mime) {
        "application/pdf" -> ".pdf"
        "application/vnd.openxmlformats-officedocument.wordprocessingml.document" -> ".docx"
        "application/msword" -> ".doc"
        "application/vnd.openxmlformats-officedocument.presentationml.presentation" -> ".pptx"
        "application/vnd.ms-powerpoint" -> ".ppt"
        "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" -> ".xlsx"
        "application/vnd.ms-excel" -> ".xls"
        "application/vnd.oasis.opendocument.text" -> ".odt"
        "application/vnd.oasis.opendocument.spreadsheet" -> ".ods"
        "application/vnd.oasis.opendocument.presentation" -> ".odp"
        "application/rtf", "text/rtf" -> ".rtf"
        "text/csv", "text/comma-separated-values" -> ".csv"
        "text/tab-separated-values" -> ".tsv"
        else -> ".txt"
    }

    companion object {
        private const val CHANNEL = "com.scanit.app/open_with"

        fun registerWith(engine: FlutterEngine, context: Context): OpenWithChannel =
            OpenWithChannel(context, MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL))

        fun uriOf(intent: Intent): Uri? = when (intent.action) {
            Intent.ACTION_VIEW -> intent.data
            Intent.ACTION_SEND -> if (Build.VERSION.SDK_INT >= 33) {
                intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableExtra(Intent.EXTRA_STREAM)
            }
            else -> null
        }
    }
}
