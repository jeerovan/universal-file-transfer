package com.jeerovan.universal_file_transfer

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.graphics.BitmapFactory
import android.media.MediaMetadataRetriever
import android.media.MediaScannerConnection
import android.os.Build
import android.os.Environment
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel.Result
import java.io.File
import java.util.concurrent.Executors

/** Public paths on the primary volume. No all-files access or library reads. */
class Downloads(private val activity: Activity) {
    private val worker = Executors.newSingleThreadExecutor()
    private var pending: Result? = null
    private val request = 45186

    @Suppress("DEPRECATION")
    private fun directoryFor(type: String): String =
        Environment.getExternalStoragePublicDirectory(type).absolutePath

    private fun writable() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.R ||
        activity.checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) ==
            PackageManager.PERMISSION_GRANTED

    fun directory(result: Result) {
        when {
            writable() -> result.success(directoryFor(Environment.DIRECTORY_DOWNLOADS))
            pending != null -> result.error("busy", "Permission request in progress", null)
            else -> {
                pending = result
                activity.requestPermissions(arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE), request)
            }
        }
    }

    fun permissionResult(code: Int): Boolean {
        if (code != request) return false
        val result = pending
        pending = null
        if (writable()) result?.success(directoryFor(Environment.DIRECTORY_DOWNLOADS))
        else result?.error("permission", "Downloads access denied", null)
        return true
    }

    // Check actual media without decoding a full-size bitmap into memory.
    fun gallery(call: MethodCall, result: Result) {
        val path = requireNotNull(call.argument<String>("path"))
        val video = call.argument<Boolean>("video") == true
        worker.execute {
            val type = try {
                if (video) {
                    val media = MediaMetadataRetriever()
                    try {
                        media.setDataSource(path)
                        if (media.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_VIDEO) == "yes")
                            Environment.DIRECTORY_MOVIES else null
                    } finally {
                        media.release()
                    }
                } else {
                    val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                    BitmapFactory.decodeFile(path, options)
                    if (options.outWidth > 0 && options.outHeight > 0)
                        Environment.DIRECTORY_PICTURES else null
                }
            } catch (_: Exception) {
                null
            }
            result.success(type?.let(::directoryFor))
        }
    }

    fun scan(path: String, result: Result) {
        val parent = File(path).parent
        if (parent !in listOf(Environment.DIRECTORY_DOWNLOADS, Environment.DIRECTORY_PICTURES,
                Environment.DIRECTORY_MOVIES).map(::directoryFor)) {
            result.error("destination", "Unexpected receive folder", null)
            return
        }
        try {
            MediaScannerConnection.scanFile(activity.applicationContext, arrayOf(path), null, null)
            result.success(null)
        } catch (_: RuntimeException) {
            result.error("scan", "Media indexing unavailable", null)
        }
    }

    fun dispose() {
        pending?.error("cancelled", "Activity closed", null)
        pending = null
        worker.shutdown()
    }
}
