package com.jeerovan.universal_file_transfer

import android.app.Activity
import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import android.system.Os
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import kotlin.concurrent.thread

/** Return metadata only. Keep provider reads and hashing on the worker. */
internal class DocumentPicker(private val activity: Activity) {
    private data class Request(
        val folder: File, val maxFiles: Int, val maxBytes: Long, val hash: Boolean,
        val reply: MethodChannel.Result, val updates: MethodChannel?,
        var cancelled: Boolean = false
    )
    private data class Document(val uri: Uri, val name: String, val size: Long?)

    private var current: Request? = null
    private var worker: Thread? = null
    private val requestCode = 0x5546

    @Suppress("DEPRECATION")
    fun open(call: MethodCall, result: MethodChannel.Result, messenger: BinaryMessenger) {
        if (current != null) return result.error("busy", "Picker already open", null)
        val folder = File(activity.cacheDir, call.argument<String>("folder")!!)
        val maxBytes = call.argument<Number>("maxBytes")?.toLong()
        val maxFiles = call.argument<Int>("maxFiles")!!
        if (!folder.name.startsWith("uft-pick-") || folder.parentFile != activity.cacheDir ||
            !folder.isDirectory || maxFiles < 1) {
            return result.error("storage", "Cannot prepare temporary files", null)
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = if (maxBytes == null) "*/*" else "image/*"
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, maxFiles > 1)
            if (maxBytes != null) {
                putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("image/png", "image/jpeg"))
            }
        }
        val updates = if (maxBytes == null && call.argument<Boolean>("progress") == true)
            MethodChannel(messenger, "com.jeerovan.uft/files/${folder.name}") else null
        current = Request(folder, maxFiles, maxBytes ?: Long.MAX_VALUE,
            call.argument<Boolean>("hash") == true, result, updates)
        try {
            activity.startActivityForResult(intent, requestCode)
        } catch (_: RuntimeException) {
            current = null
            result.error("unavailable", "Cannot open file picker", null)
        }
    }

    fun handle(code: Int, status: Int, data: Intent?): Boolean {
        if (code != requestCode) return false
        val request = current ?: return true
        if (worker != null) return true
        if (status != Activity.RESULT_OK || request.cancelled) {
            current = null
            request.reply.success(emptyList<String>())
            return true
        }
        request.updates?.invokeMethod("selected", emptyList<String>())
        worker = thread(name = "uft-pick") {
            val paths = try {
                val clip = data?.clipData
                val count = clip?.itemCount ?: 1
                if (count !in 1..request.maxFiles) throw IOException()
                // Query the entire batch before a large first stream can delay
                // the remaining names. Never send content URIs to Flutter.
                val documents = List(count) { index ->
                    if (Thread.currentThread().isInterrupted) throw IOException()
                    val uri = if (clip == null) data?.data else clip.getItemAt(index).uri
                    if (uri == null || uri.scheme != ContentResolver.SCHEME_CONTENT) throw IOException()
                    describe(uri)
                }
                if (request.updates != null) {
                    publish(request, "selected", documents.map { mapOf("name" to it.name, "size" to it.size) })
                }
                var bytes = 0L
                var last = System.nanoTime()
                val progress: ((Int) -> Unit)? = if (request.updates == null) null else { n ->
                    bytes += n
                    val now = System.nanoTime()
                    if (now - last >= 100_000_000L) {
                        last = now
                        publish(request, "copied", bytes)
                    }
                }
                documents.mapIndexed { index, doc ->
                    if (Thread.currentThread().isInterrupted) throw IOException()
                    stage(request, index, doc, progress)
                }
            } catch (_: Exception) {
                // Report a single failure. Dart owns and removes the entire staging folder.
                null
            }
            activity.runOnUiThread {
                if (current !== request) return@runOnUiThread
                current = null
                worker = null
                if (request.cancelled) request.reply.success(emptyList<String>())
                else if (paths == null) request.reply.error("read", "Cannot read selection", null)
                else request.reply.success(paths)
            }
        }
        return true
    }

    private fun publish(request: Request, method: String, payload: Any) {
        activity.runOnUiThread {
            if (current === request && !request.cancelled) request.updates?.invokeMethod(method, payload)
        }
    }

    fun cancel(folder: String) {
        val request = current ?: return
        if (request.folder.name != folder || request.updates == null) return
        request.cancelled = true
        worker?.interrupt()
    }

    private fun describe(uri: Uri): Document {
        val resolver = activity.contentResolver
        val columns = arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
        return resolver.query(uri, columns, null, null, null).use { cursor ->
            if (cursor == null || !cursor.moveToFirst()) throw IOException()
            val name = cursor.getString(cursor.getColumnIndexOrThrow(columns[0])) ?: throw IOException()
            val pos = cursor.getColumnIndex(columns[1])
            val size = if (pos < 0 || cursor.isNull(pos)) null else cursor.getLong(pos).takeIf { it >= 0 }
            Document(uri, name, size)
        }
    }

    private fun stage(request: Request, index: Int, doc: Document, progress: ((Int) -> Unit)?): Any {
        val digest = if (request.hash) MessageDigest.getInstance("SHA-256") else null
        val file = (activity.contentResolver.openInputStream(doc.uri) ?: throw IOException()).use { input ->
            copyDocument(request.folder, index, doc.name, doc.size, request.maxBytes, input, digest, progress)
        }
        if (digest == null) return file.path
        // File.lastModified() can discard milliseconds on Android. Match
        // Dart File.stat() exactly so an unchanged copy is not hashed twice.
        val modified = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            val stamp = Os.stat(file.path).st_mtim
            modificationMillis(stamp.tv_sec, stamp.tv_nsec)
        } else file.lastModified()
        return mapOf("path" to file.path, "size" to file.length(), "modified" to modified,
            "sha256" to digest.digest().joinToString("") { "%02x".format(it) })
    }

    fun dispose() {
        current = null
        worker?.interrupt()
    }
}
