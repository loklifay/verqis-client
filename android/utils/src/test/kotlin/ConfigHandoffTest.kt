package io.verqis.client.util

import java.io.File
import javax.crypto.KeyGenerator
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment

/** The keystore is absent here, so the key is a plain one, and each handoff stands for a process. */
@RunWith(RobolectricTestRunner::class)
class ConfigHandoffTest {

    private val directory = RuntimeEnvironment.getApplication().noBackupFilesDir
    private val key = KeyGenerator.getInstance("AES").apply { init(256) }.generateKey()

    private fun process() = SealedHandoff(directory) { key }

    private fun files(): List<File> = File(directory, "handoff").listFiles().orEmpty().toList()

    @Before
    fun setUp() {
        File(directory, "handoff").deleteRecursively()
    }

    @Test
    fun `what one process hands over the other reads by name, more than a binder transaction carries`() {
        val config = """{"protocol":"awg","splitTunnelSites":[${(1..20_000).joinToString { "\"10.${it / 256 % 256}.${it % 256}.0/24\"" }}]}"""

        val name = checkNotNull(process().put(config))

        assertEquals(config, process().read(name))
    }

    @Test
    fun `a read leaves the config for a redelivered start`() {
        val name = checkNotNull(process().put("""{"protocol":"xray"}"""))

        process().read(name)

        assertEquals("""{"protocol":"xray"}""", process().read(name))
    }

    @Test
    fun `the config is not in the clear`() {
        process().put("PrivateKey = secret")

        assertFalse(String(files().single().readBytes(), Charsets.ISO_8859_1).contains("secret"))
    }

    @Test
    fun `a sealed config does not open under another name`() {
        val handoff = process()
        val first = checkNotNull(handoff.put("""{"protocol":"awg"}"""))
        val second = checkNotNull(handoff.put("""{"protocol":"xray"}"""))
        val sealedFirst = files().single { it.name.startsWith(first) }
        sealedFirst.copyTo(files().single { it.name.startsWith(second) }, overwrite = true)

        assertNull(handoff.read(second))
    }

    @Test
    fun `nothing is handed over without a key`() {
        assertNull(SealedHandoff(directory) { null }.put("""{"protocol":"awg"}"""))
        assertEquals(emptyList<File>(), files())
    }

    @Test
    fun `a dropped config is gone`() {
        val handoff = process()
        val name = checkNotNull(handoff.put("""{"protocol":"awg"}"""))

        handoff.drop(name)

        assertNull(handoff.read(name))
    }

    @Test
    fun `a name outside the handoff is never read`() {
        File(directory, "last_config.sealed").writeText("anything")

        assertNull(process().read("../last_config"))
    }

    @Test
    fun `what nobody took for an hour goes with the next hand-over`() {
        val handoff = process()
        val stale = checkNotNull(handoff.put("""{"protocol":"awg"}"""))
        files().single().setLastModified(System.currentTimeMillis() - 2 * 60 * 60 * 1000L)

        val fresh = handoff.put("""{"protocol":"xray"}""")

        assertNull(handoff.read(stale))
        assertNotNull(fresh?.let(handoff::read))
    }
}
