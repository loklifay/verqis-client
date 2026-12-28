package io.verqis.client.util

import android.content.Context
import java.io.File
import java.security.Key
import javax.crypto.KeyGenerator
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment

@RunWith(RobolectricTestRunner::class)
class FormerNamesTest {

    private val app = RuntimeEnvironment.getApplication()
    private val sharedPrefs = File(app.applicationInfo.dataDir, "shared_prefs")
    private val record = File(app.noBackupFilesDir, "last_config.sealed")
    private val formerLock = File(app.noBackupFilesDir, "org.amnezia.vpn.record.lock")
    private val formerKey = aesKey()
    private val currentKey = aesKey()

    private class FakeKeys(vararg entries: Pair<String, Key>) : KeyEntries {
        val entries = mutableMapOf(*entries)
        var broken = false
        var opened = 0

        private fun open() {
            opened++
            if (broken) error("no keystore")
        }

        override fun key(alias: String): Key? {
            open()
            return entries[alias]
        }

        override fun contains(alias: String): Boolean {
            open()
            return alias in entries
        }

        override fun delete(alias: String) {
            open()
            entries.remove(alias)
        }
    }

    private fun aesKey(): Key = KeyGenerator.getInstance("AES").apply { init(256) }.generateKey()

    private fun write(name: String) {
        app.getSharedPreferences(name, Context.MODE_PRIVATE).edit().putString("key", "value").commit()
    }

    private fun files(): Set<String> = sharedPrefs.list().orEmpty().toSet()

    private fun oldInstall(): FakeKeys {
        for (name in listOf("org.amnezia.vpn.prefs", "org.amnezia.vpn.prefs.secure", "org.amnezia.vpn.prefs.ui", "org.amnezia.vpn.prefs.AwgService")) {
            write(name)
        }
        formerLock.writeText("")
        return FakeKeys(
            "org.amnezia.vpn.record" to formerKey,
            "_androidx_security_master_key_" to aesKey(),
            "io.verqis.client.record" to currentKey
        )
    }

    @Before
    fun setUp() {
        sharedPrefs.deleteRecursively()
        record.delete()
        formerLock.delete()
    }

    @Test
    fun `everything the former names left is removed and the current names stay`() {
        val keys = oldInstall()
        write("io.verqis.client.prefs.ui")
        assertTrue(SealedRecord(record) { formerKey }.write("{config}", RecordRevision(1, 1)))

        removeFormerNames(app, keys)

        assertEquals(setOf("io.verqis.client.prefs.ui.xml"), files())
        assertEquals(setOf("io.verqis.client.record"), keys.entries.keys)
        assertFalse(record.exists())
        assertFalse(formerLock.exists())
    }

    @Test
    fun `a record already sealed under the current key survives`() {
        val keys = oldInstall()
        assertTrue(SealedRecord(record) { currentKey }.write("{config}", RecordRevision(1, 1)))

        removeFormerNames(app, keys)

        assertEquals("{config}", SealedRecord(record) { currentKey }.read())
        assertFalse("org.amnezia.vpn.record" in keys.entries)
    }

    @Test
    fun `with nothing left the keystore is not opened`() {
        val keys = oldInstall()
        removeFormerNames(app, keys)
        val opened = keys.opened

        removeFormerNames(app, keys)

        assertEquals(opened, keys.opened)
    }

    @Test
    fun `either the settings files or the lock alone mark a keystore still to clean`() {
        for (mark in listOf({ write("org.amnezia.vpn.prefs") }, { formerLock.writeText("") })) {
            setUp()
            mark()
            val keys = FakeKeys("org.amnezia.vpn.record" to formerKey, "_androidx_security_master_key_" to aesKey())

            removeFormerNames(app, keys)

            assertEquals(emptySet<String>(), keys.entries.keys)
            assertEquals(emptySet<String>(), files())
            assertFalse(formerLock.exists())
        }
    }

    @Test
    fun `a keystore failure leaves the files to try again on a later start`() {
        val keys = oldInstall()
        keys.broken = true

        removeFormerNames(app, keys)

        assertTrue("org.amnezia.vpn.prefs.secure.xml" in files())
        assertTrue(formerLock.exists())

        keys.broken = false
        removeFormerNames(app, keys)

        assertEquals(emptySet<String>(), files())
        assertEquals(setOf("io.verqis.client.record"), keys.entries.keys)
    }
}
