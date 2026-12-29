package com.jeerovan.universal_file_transfer

import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.InterruptedIOException
import java.security.MessageDigest

internal fun modificationMillis(seconds: Long, nanos: Long): Long =
    seconds * 1000L + nanos / 1_000_000L

/** Give each document its own directory so equal display names never alias. */
internal fun copyDocument(
    folder: File, index: Int, name: String, size: Long?, limit: Long, input: InputStream,
    digest: MessageDigest? = null, progress: ((Int) -> Unit)? = null
): File {
    if (name.isBlank() || name == "." || name == ".." ||
        name.any { it == '/' || it == '\\' || it == '\u0000' } ||
        name.toByteArray().size > 240 || (size != null && size > limit)
    ) throw IOException("Invalid document")

    val parent = File(folder, index.toString())
    if (!parent.mkdir()) throw IOException("Cannot prepare document")
    val target = File(parent, name)
    var complete = false
    try {
        val buffer = ByteArray(64 * 1024)
        var total = 0L
        target.outputStream().use { output ->
            while (true) {
                if (Thread.currentThread().isInterrupted) throw InterruptedIOException()
                val n = input.read(buffer)
                if (n < 0) break
                if (n == 0 || n > limit - total) throw IOException("Invalid document length")
                output.write(buffer, 0, n)
                digest?.update(buffer, 0, n)
                total += n
                progress?.invoke(n)
            }
        }
        if (size != null && total != size) throw IOException("Document size changed")
        complete = true
        return target
    } finally {
        if (!complete) target.delete()
    }
}
