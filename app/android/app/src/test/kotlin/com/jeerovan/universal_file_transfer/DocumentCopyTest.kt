package com.jeerovan.universal_file_transfer

import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.IOException
import java.io.InputStream
import java.security.MessageDigest

class DocumentCopyTest {
    @get:Rule val temp = TemporaryFolder()

    @Test fun preserveSubsecondFileTimesForDartStat() {
        // File.lastModified() reported zero fractional milliseconds on the A30.
        val seconds = 1_700_000_000L
        assertEquals(1_700_000_000_369L, modificationMillis(seconds, 369_999_999L))
        assertEquals(1_700_000_000_501L, modificationMillis(seconds, 501_000_000L))
        assertEquals(1_700_000_000_000L, modificationMillis(seconds, 0L))
    }

    @Test fun largerThanPhoneHeapWithUnknownSize() {
        val length = 200L * 1024 * 1024 + 13
        val expected = MessageDigest.getInstance("SHA-256")
        val input = object : InputStream() {
            var left = length
            override fun read(): Int = error("Use buffered reads")
            override fun read(b: ByteArray, off: Int, len: Int): Int {
                check(len in 1..65536 && b.size <= 65536)
                if (left == 0L) return -1
                val count = minOf(left, len.toLong()).toInt()
                b.fill((left % 251).toByte(), off, off + count)
                expected.update(b, off, count)
                left -= count
                return count
            }
        }
        val staged = MessageDigest.getInstance("SHA-256")
        var copied = 0L
        val file = copyDocument(temp.root, 0, "fixture.bin", null, Long.MAX_VALUE, input, staged) { n ->
            assertTrue(n in 1..65536)
            copied += n
            assertEquals(length - input.left, copied)
        }
        assertEquals(length, copied)
        assertEquals(length, file.length())
        val actual = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { source ->
            val b = ByteArray(16384)
            while (true) {
                val n = source.read(b)
                if (n < 0) break
                actual.update(b, 0, n)
            }
        }
        val digest = expected.digest()
        assertArrayEquals(digest, actual.digest())
        assertArrayEquals(digest, staged.digest())
    }

    @Test fun interruptAfterFirstChunkRemovesPartialCopy() {
        var copied = 0
        try {
            assertThrows(java.io.InterruptedIOException::class.java) {
                copyDocument(temp.root, 0, "cancel", null, Long.MAX_VALUE, ByteArray(100000).inputStream()) { n ->
                    copied += n
                    Thread.currentThread().interrupt()
                }
            }
        } finally {
            Thread.interrupted()
        }
        assertEquals(65536, copied)
        assertFalse(temp.root.walkTopDown().any { it.isFile })
    }

    @Test fun duplicateNamesAndEmptyFilesAreIndependent() {
        val empty = MessageDigest.getInstance("SHA-256")
        val nonempty = MessageDigest.getInstance("SHA-256")
        val first = copyDocument(temp.root, 0, "same", 0L, 4, "".byteInputStream(), empty)
        val next = copyDocument(temp.root, 1, "same", 1L, 4, "b".byteInputStream(), nonempty)
        assertArrayEquals(MessageDigest.getInstance("SHA-256").digest(), empty.digest())
        assertArrayEquals(MessageDigest.getInstance("SHA-256").digest("b".toByteArray()), nonempty.digest())
        assertEquals("", first.readText())
        assertEquals("b", next.readText())
    }

    @Test fun rejectTraversalTruncationAndExcessBeforePublishing() {
        for (name in listOf("..", "../outside", "/absolute", "a\\b")) {
            assertThrows(IOException::class.java) {
                copyDocument(temp.root, 0, name, 1L, 4, "x".byteInputStream())
            }
        }
        for ((i, size) in listOf(4L, null, 1L).withIndex()) {
            assertThrows(IOException::class.java) {
                copyDocument(temp.root, i, "test", size, if (i == 1) 2L else 6L, "abc".byteInputStream())
            }
        }
        assertFalse(temp.root.walkTopDown().any { it.isFile })
    }
}
