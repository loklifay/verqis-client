package io.verqis.client.util

import java.io.File
import java.nio.ByteBuffer
import java.nio.file.Files
import java.nio.file.StandardOpenOption.CREATE_NEW
import java.nio.file.StandardOpenOption.SPARSE
import java.nio.file.StandardOpenOption.WRITE
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class LogFileTest {

    private val directory = Files.createTempDirectory("logfile").toFile()
    private var now = 1_000L
    private val log = LogFile({ directory }, { now })
    private val current = File(directory, "verqisVPN.log")
    private val rotated = File(directory, "verqisVPN.rotate.log")

    @After
    fun tearDown() {
        log.close()
        directory.deleteRecursively()
    }

    private fun oversized() = current.writeText("x".repeat(1_048_577))

    /** 500 MB of zeros on disk only where the file system keeps them sparse. */
    private fun endingIn(file: File, end: String) {
        Files.newByteChannel(file.toPath(), CREATE_NEW, WRITE, SPARSE).use { channel ->
            channel.position(500L * 1024 * 1024 - end.length)
            channel.write(ByteBuffer.wrap(end.toByteArray()))
        }
    }

    @Test
    fun `a busy lock skips the rotation and the line still goes to the current file`() {
        oversized()
        val held = CountDownLatch(1)
        val release = CountDownLatch(1)
        val holder = thread {
            log.locked(wait = true) {
                held.countDown()
                release.await()
            }
        }
        var writer: Thread? = null
        try {
            assertTrue("the lock was not taken", held.await(10, TimeUnit.SECONDS))
            writer = thread { log.append("a line\n".toByteArray(), now) }
            writer.join(10_000)
            assertFalse("the line waited for the lock", writer.isAlive)
        } finally {
            release.countDown()
            holder.join(10_000)
            writer?.join(10_000)
        }
        assertFalse(holder.isAlive)
        assertFalse(rotated.exists())
        assertTrue(current.readText().endsWith("a line\n"))
    }

    @Test
    fun `the size is looked at again after enough lines`() {
        log.append("first\n".toByteArray(), now)

        oversized()
        repeat(128) { log.append("line\n".toByteArray(), now) }

        assertTrue(rotated.exists())
    }

    @Test
    fun `a rotation does not happen under the limit`() {
        current.writeText("x".repeat(1_048_576))

        log.append("a line\n".toByteArray(), now)

        assertFalse(rotated.exists())
    }

    @Test
    fun `an action does not run when the lock cannot be opened`() {
        directory.deleteRecursively()
        directory.writeText("a file in the way")

        assertNull(log.locked(wait = true) { "ran" })

        directory.delete()
    }

    @Test
    fun `a smaller limit rotates at half of it`() {
        log.limitBytes = 1_000L
        current.writeText("x".repeat(501))

        log.append("a line\n".toByteArray(), now)

        assertTrue(rotated.exists())
    }

    @Test
    fun `a limit of zero is the default`() {
        log.limitBytes = 0L

        assertEquals(2_097_152L, log.limitBytes)
    }

    @Test
    fun `a trim within the limit leaves both files alone`() {
        rotated.writeText("older\n")
        current.writeText("newer\n")

        log.trim()

        assertEquals("older\nnewer\n", log.read().text)
    }

    @Test
    fun `a trim past a smaller limit keeps only the newest whole lines`() {
        rotated.writeText("rotated line\n".repeat(100))
        current.writeText((1..100).joinToString("") { "line $it\n" })
        log.limitBytes = 40L

        log.trim()

        assertFalse(current.exists())
        assertEquals("line 99\nline 100\n", rotated.readText())
    }

    @Test
    fun `reading joins the rotated file and the current one`() {
        rotated.writeText("older\n")
        current.writeText("newer\n")

        assertEquals(LogText("older\nnewer\n", cutOlder = false, bytes = 12L), log.read())
    }

    @Test
    fun `a file an older build left far past the limit is read only from its newest end`() {
        endingIn(rotated, "\nolder line\n")
        current.writeText("newer line\n")

        assertEquals(LogText("older line\nnewer line\n", cutOlder = true, bytes = 22L), log.read())
    }

    @Test
    fun `a current file past the limit hides the older one behind its gap`() {
        rotated.writeText("before the gap\n")
        endingIn(current, "\nnewest line\n")

        assertEquals(LogText("newest line\n", cutOlder = true, bytes = 12L), log.read())
    }

    @Test
    fun `the size of what is read is that of its text, replaced bytes and an error included`() {
        fun assertCounted() = log.read().let { assertEquals(it.text.toByteArray().size.toLong(), it.bytes) }

        assertEquals(0L, log.read().bytes)

        rotated.writeText("handshake \u2192 done\n")
        current.writeBytes("broken ".toByteArray() + byteArrayOf(0xE2.toByte(), 0x86.toByte()) + "\n".toByteArray())
        assertTrue(log.read().text.contains('\uFFFD'))
        assertCounted()

        current.delete()
        current.mkdirs()
        assertTrue(log.read().text.startsWith("handshake \u2192 done\n"))
        assertTrue(log.read().bytes > rotated.length())
        assertCounted()
    }

    @Test
    fun `a trim brings a file an older build left far past the limit within it`() {
        endingIn(current, "\nnewest line\n")

        log.trim()

        assertFalse(current.exists())
        assertTrue(rotated.length() <= 1_048_576L)
        assertEquals("newest line\n", rotated.readText())
    }

    @Test
    fun `a line born before another process cleared the log is dropped`() {
        val clearing = LogFile({ directory }, { now })
        val bornEarlier = now - 1

        assertTrue(clearing.deleteAll())
        log.append("queued before the clear\n".toByteArray(), bornEarlier)
        log.append("after it\n".toByteArray(), now)

        assertEquals("after it\n", current.readText())
        clearing.close()
    }

    @Test
    fun `a mark ahead of the clock is from before a reboot and drops nothing`() {
        assertTrue(log.deleteAll())
        now = 10L

        log.append("after the reboot\n".toByteArray(), 5L)

        assertEquals("after the reboot\n", current.readText())
    }

    @Test
    fun `a clear says when a file outlived it`() {
        current.mkdirs()
        File(current, "in the way").writeText("x")

        assertFalse(log.deleteAll())
    }

    @Test
    fun `a clear says when it could not be marked for the other processes`() {
        current.writeText("old\n")
        File(directory, ".cleared").mkdirs()

        assertFalse(log.deleteAll())
        assertFalse(current.exists())
    }

    @Test
    fun `a clear says when the lock could not be taken`() {
        directory.deleteRecursively()
        directory.writeText("a file in the way")

        assertFalse(log.deleteAll())

        directory.delete()
    }
}
