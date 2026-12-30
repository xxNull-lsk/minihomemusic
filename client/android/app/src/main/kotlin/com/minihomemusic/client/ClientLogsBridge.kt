package com.minihomemusic.client

import android.content.ContentValues
import android.content.Context
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.nio.charset.StandardCharsets

/**
 * Saves exported client log files on Android.
 *
 * Android 10+ (API 29) writes into the shared Downloads collection through
 * MediaStore so the file lands in "下载/MiniHomeMusic" without any storage
 * permission. Older versions fall back to the app's external documents
 * directory. If MediaStore fails on API 29+, the same app directory fallback
 * is used; Dart falls back to the app documents directory when this channel
 * reports an error.
 */
object ClientLogsBridge {
    private const val CHANNEL_NAME = "minihomemusic/client_logs"
    private const val TAG = "MiniHomeMusic"
    private const val EXPORT_SUBDIR = "client_log_export"
    private const val DOWNLOAD_SUBDIR = "MiniHomeMusic"
    private const val DEFAULT_FILE_NAME = "minihomemusic-client-logs.txt"
    private const val DEFAULT_MIME_TYPE = "text/plain"
    private const val MAX_FILE_NAME_LENGTH = 128

    private var channel: MethodChannel? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    fun attach(flutterEngine: FlutterEngine, context: Context) {
        val applicationContext = context.applicationContext
        val methodChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL_NAME,
        )
        methodChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "saveLogFile" -> {
                    val arguments = call.arguments as? Map<*, *>
                    if (arguments == null) {
                        result.error("INVALID_ARGS", "Missing log file arguments", null)
                        return@setMethodCallHandler
                    }
                    val rawName = arguments["name"]?.toString() ?: ""
                    val content = arguments["content"]?.toString() ?: ""
                    val rawMime = arguments["mime"]?.toString() ?: ""
                    val safeName = sanitizeFileName(rawName)
                    val mimeType = rawMime.trim().ifEmpty { DEFAULT_MIME_TYPE }
                    val bytes = content.toByteArray(StandardCharsets.UTF_8)

                    Thread({
                        try {
                            val savedPath = saveLogFile(
                                applicationContext,
                                safeName,
                                mimeType,
                                bytes,
                            )
                            mainHandler.post { result.success(savedPath) }
                        } catch (error: Exception) {
                            Log.w(TAG, "Failed to save client log file", error)
                            mainHandler.post {
                                result.error(
                                    "CLIENT_LOG_SAVE_FAILED",
                                    error.message ?: "保存日志文件失败",
                                    null,
                                )
                            }
                        }
                    }, "MiniHomeMusic-ClientLogs").start()
                }
                else -> result.notImplemented()
            }
        }
        channel = methodChannel
    }

    private fun sanitizeFileName(raw: String): String {
        val cleaned = buildString {
            for (ch in raw) {
                when {
                    ch == '/' || ch == '\\' -> append('_')
                    ch.code < 0x20 || ch.code == 0x7F -> Unit
                    else -> append(ch)
                }
            }
        }.trim()
        val trimmed = if (cleaned.length > MAX_FILE_NAME_LENGTH) {
            cleaned.substring(0, MAX_FILE_NAME_LENGTH).trim()
        } else {
            cleaned
        }
        if (trimmed.isEmpty() || trimmed == "." || trimmed == "..") {
            return DEFAULT_FILE_NAME
        }
        return trimmed
    }

    private fun saveLogFile(
        context: Context,
        name: String,
        mimeType: String,
        bytes: ByteArray,
    ): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            return try {
                saveToDownloads(context, name, mimeType, bytes)
            } catch (error: Exception) {
                Log.w(TAG, "MediaStore download save failed, using app directory", error)
                saveToAppDirectory(context, name, bytes)
            }
        }
        return saveToAppDirectory(context, name, bytes)
    }

    private fun saveToDownloads(
        context: Context,
        name: String,
        mimeType: String,
        bytes: ByteArray,
    ): String {
        val resolver = context.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
            put(
                MediaStore.MediaColumns.RELATIVE_PATH,
                Environment.DIRECTORY_DOWNLOADS + "/" + DOWNLOAD_SUBDIR,
            )
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
            ?: throw IOException("无法在下载目录创建日志文件")
        try {
            val stream = resolver.openOutputStream(uri)
                ?: throw IOException("无法打开下载目录中的日志文件")
            stream.use { output ->
                output.write(bytes)
                output.flush()
            }
            val finished = ContentValues().apply {
                put(MediaStore.MediaColumns.IS_PENDING, 0)
            }
            resolver.update(uri, finished, null, null)
        } catch (error: Exception) {
            try {
                resolver.delete(uri, null, null)
            } catch (_: Exception) {
                // The pending row is best-effort cleanup; surface the original error.
            }
            throw error
        }
        return "下载/$DOWNLOAD_SUBDIR/$name"
    }

    private fun saveToAppDirectory(
        context: Context,
        name: String,
        bytes: ByteArray,
    ): String {
        val base = context.getExternalFilesDir(Environment.DIRECTORY_DOCUMENTS)
            ?: context.filesDir
        val dir = File(base, EXPORT_SUBDIR)
        if (!dir.exists() && !dir.mkdirs() && !dir.isDirectory) {
            throw IOException("无法创建日志导出目录")
        }
        val file = File(dir, name)
        file.writeBytes(bytes)
        return file.absolutePath
    }
}
