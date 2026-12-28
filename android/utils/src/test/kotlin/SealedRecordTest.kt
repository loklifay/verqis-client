package io.verqis.client.util

import java.io.File
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment

/** The keystore is absent here, so the key is a plain one, and each record stands for a process. */
@RunWith(RobolectricTestRunner::class)
class SealedRecordTest {

    private val file = File(RuntimeEnvironment.getApplication().noBackupFilesDir, "record.sealed")
    private val key = KeyGenerator.getInstance("AES").apply { init(256) }.generateKey()

    private var clock = 0L

    private fun process() = SealedRecord(file) { key }

    private fun offered() = RecordRevision(1, ++clock)

    @Before
    fun setUp() {
        file.delete()
    }

    @Test
    fun `what one process writes the other reads`() {
        val awg = process()
        val xray = process()
        assertNull(awg.read())

        assertTrue(xray.write("""{"protocol":"xray"}""", offered()))

        assertEquals("""{"protocol":"xray"}""", awg.read())
    }

    @Test
    fun `a process that read the record sees the write of another after it`() {
        val awg = process()
        val xray = process()
        awg.write("""{"protocol":"awg"}""", offered())
        assertEquals("""{"protocol":"awg"}""", awg.read())

        xray.write("""{"protocol":"xray"}""", offered())

        assertEquals("""{"protocol":"xray"}""", awg.read())
    }

    @Test
    fun `the record is not in the clear`() {
        process().write("PrivateKey = secret", offered())

        assertFalse(String(file.readBytes(), Charsets.ISO_8859_1).contains("secret"))
    }

    @Test
    fun `a record sealed under a key that is gone reads as nothing`() {
        process().write("config", offered())
        val other = KeyGenerator.getInstance("AES").apply { init(256) }.generateKey()

        assertNull(SealedRecord(file) { other }.read())
        assertNull(SealedRecord(file) { other }.open())
    }

    @Test
    fun `a record the keystore cannot open now is not a record that is not there`() {
        process().write("config", offered())

        assertThrows(RecordUnavailableException::class.java) { SealedRecord(file) { null }.open() }
        assertNull(SealedRecord(file) { null }.read())
    }

    @Test
    fun `without a key nothing is written`() {
        file.delete()

        assertFalse(SealedRecord(file) { null }.write("config", offered()))
        assertFalse(file.exists())
    }

    @Test
    fun `no temporary file is left behind`() {
        process().write("config", offered())

        assertEquals(listOf(file.name), file.parentFile?.list()?.filter { it.startsWith(file.name) })
    }

    @Test
    fun `a write offered before the kept one is dropped however late it lands`() {
        val leaving = process()
        val taking = process()
        val early = offered()

        assertTrue(taking.write("C", offered()))
        assertTrue(leaving.write("B", early))

        assertEquals("C", leaving.read())
    }

    @Test
    fun `a cleared record stays cleared under a write offered before the clear`() {
        val early = offered()
        process().clear(offered())

        assertTrue(process().write("B", early))

        assertNull(process().read())
    }

    @Test
    fun `a write offered after the clear is kept`() {
        process().clear(offered())

        process().write("C", offered())

        assertEquals("C", process().read())
    }

    @Test
    fun `a clear needs no key`() {
        process().write("config", offered())

        assertTrue(SealedRecord(file) { null }.clear(offered()))

        assertNull(process().read())
    }

    @Test
    fun `an unknown boot orders nothing`() {
        process().write("C", RecordRevision(1, 1_000))

        process().write("B", RecordRevision(RecordRevision.UNKNOWN_BOOT, 1))

        assertEquals("B", process().read())
    }

    @Test
    fun `a later boot wins over a larger clock of the boot before`() {
        process().write("before", RecordRevision(1, 1_000_000))

        process().write("after", RecordRevision(2, 1))

        assertEquals("after", process().read())
    }

    @Test
    fun `the revision cannot be moved off its value`() {
        process().write("config", RecordRevision(1, 5))
        val bytes = file.readBytes()
        bytes[13] = (bytes[13] + 1).toByte()
        file.writeBytes(bytes)

        assertNull(process().read())
    }

    @Test
    fun `a record whose later revision does not open is replaced by the next write`() {
        process().write("config", RecordRevision(1, 5))
        val bytes = file.readBytes()
        bytes[12] = (bytes[12] + 1).toByte()
        file.writeBytes(bytes)

        assertTrue(process().write("next", offered()))

        assertEquals("next", process().read())
    }

    @Test
    fun `a later record cut short is replaced by the next write`() {
        process().write("config", RecordRevision(1, 1_000))
        val bytes = file.readBytes()

        listOf(0, 1, 13, 14, 15, bytes.size - 1).forEach { size ->
            file.writeBytes(bytes.copyOf(size))

            assertTrue(process().write("next $size", offered()))

            assertEquals("next $size", process().read())
        }
    }

    @Test
    fun `without a key a later record stands unchecked`() {
        process().write("config", RecordRevision(1, 1_000))

        assertTrue(SealedRecord(file) { null }.clear(offered()))

        assertEquals("config", process().read())
    }

    @Test
    fun `a record of the first format is read and replaced by any write`() {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key) }
        val sealed = cipher.doFinal("former".toByteArray())
        file.writeBytes(byteArrayOf(1, cipher.iv.size.toByte(), *cipher.iv, *sealed))
        assertEquals("former", process().read())

        process().write("current", offered())

        assertEquals("current", process().read())
    }
}
