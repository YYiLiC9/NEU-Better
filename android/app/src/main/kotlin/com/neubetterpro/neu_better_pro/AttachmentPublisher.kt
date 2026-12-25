package com.neubetterpro.neu_better_pro

import android.content.ContentValues
import android.content.Context
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File

/**
 * Publishes completed mail attachments from private cache to public Downloads
 * (MediaStore on API 29+, direct rename on older releases) on a background task queue.
 */
class AttachmentPublisher(private val context: Context) {
    fun register(messenger: BinaryMessenger) {
        val channel = MethodChannel(
            messenger,
            CHANNEL_NAME,
            StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue(),
        )
        channel.setMethodCallHandler { call, result ->
            if (call.method != "publishAttachment") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val fileName = call.argument<String>("fileName")
            val mime = call.argument<String>("mime") ?: "application/octet-stream"
            val path = call.argument<String>("path")
            if (fileName.isNullOrEmpty() || path.isNullOrEmpty()) {
                result.error("bad_args", "Missing attachment file name or path", null)
                return@setMethodCallHandler
            }
            try {
                val source = File(path).canonicalFile
                val privateCache = context.cacheDir.canonicalFile
                require(source.path.startsWith(privateCache.path + File.separator) && source.isFile)
                result.success(publish(fileName, mime, source))
            } catch (error: Exception) {
                result.error("save_failed", error.message, null)
            }
        }
    }

    private fun publish(fileName: String, mime: String, source: File): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = context.contentResolver
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, fileName)
                put(MediaStore.Downloads.MIME_TYPE, mime)
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val collection = MediaStore.Downloads.getContentUri(
                MediaStore.VOLUME_EXTERNAL_PRIMARY,
            )
            val uri = resolver.insert(collection, values)
                ?: throw IllegalStateException("无法创建下载条目")
            try {
                val output = resolver.openOutputStream(uri)
                    ?: throw IllegalStateException("无法打开下载输出流")
                output.use { sink -> source.inputStream().use { it.copyTo(sink) } }
                values.clear()
                values.put(MediaStore.Downloads.IS_PENDING, 0)
                check(resolver.update(uri, values, null, null) > 0)
                return uri.toString()
            } catch (error: Exception) {
                runCatching { resolver.delete(uri, null, null) }
                throw error
            }
        }
        val dir = Environment.getExternalStoragePublicDirectory(
            Environment.DIRECTORY_DOWNLOADS,
        )
        if (!dir.exists()) dir.mkdirs()
        val temporary = File.createTempFile(".neu-attachment-", ".part", dir)
        try {
            source.inputStream().use { input ->
                temporary.outputStream().use { input.copyTo(it) }
            }
            val dot = fileName.lastIndexOf('.')
            var target = File(dir, fileName)
            var index = 1
            while (!target.createNewFile()) {
                val candidate = if (dot > 0) {
                    "${fileName.substring(0, dot)}($index)${fileName.substring(dot)}"
                } else {
                    "$fileName($index)"
                }
                target = File(dir, candidate)
                index++
            }
            if (!temporary.renameTo(target)) {
                target.delete()
                throw IllegalStateException("无法发布下载文件")
            }
            return target.absolutePath
        } finally {
            temporary.delete()
        }
    }

    companion object {
        const val CHANNEL_NAME = "neu_better/files"
    }
}
