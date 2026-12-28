package io.verqis.client.util

import android.content.Context
import android.content.SharedPreferences
import java.io.File
import java.security.Key
import javax.crypto.KeyGenerator
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment

/** No keystore here: a test that needs a sealing key passes one. */
@RunWith(RobolectricTestRunner::class)
class PrefsTest {

    private val app = RuntimeEnvironment.getApplication()
    private val key: Key = KeyGenerator.getInstance("AES").apply { init(256) }.generateKey()

    private fun prefs(name: String): SharedPreferences = app.getSharedPreferences(name, Context.MODE_PRIVATE)

    private val sealedFile get() = File(app.noBackupFilesDir, "last_config.sealed")

    @Before
    fun setUp() {
        File(app.applicationInfo.dataDir, "shared_prefs").deleteRecursively()
        sealedFile.delete()
        for (name in listOf("org.amnezia.vpn.prefs.ui", "io.verqis.client.prefs.ui", "io.verqis.client.prefs.AwgService")) {
            prefs(name).edit().clear().commit()
        }
    }

    private fun sealedRecordReader(): String? = SealedRecord(sealedFile) { key }.read()

    @Test
    fun `a key absent everywhere reads as the default of its type`() {
        Prefs.init(app)

        assertEquals(0L, Prefs.ui.read<Long>("nothing"))
        assertEquals(0, Prefs.ui.read<Int>("nothing"))
        assertEquals(0f, Prefs.ui.read<Float>("nothing"))
        assertEquals("", Prefs.ui.read<String>("nothing"))
        assertFalse(Prefs.ui.read<Boolean>("nothing"))
    }

    @Test
    fun `an unsupported type is an argument error`() {
        Prefs.init(app)

        assertThrows(IllegalArgumentException::class.java) { Prefs.ui.read<Double>("nothing") }
    }

    @Test
    fun `values of all five types come back and null removes a string`() {
        Prefs.init(app)
        val store = Prefs.engine("AwgService")

        store.write("flag", true)
        store.write("text", "value")
        store.write("int", 5)
        store.write("long", 6L)
        store.write("float", 1.5f)

        assertTrue(store.read<Boolean>("flag"))
        assertEquals("value", store.read<String>("text"))
        assertEquals(5, store.read<Int>("int"))
        assertEquals(6L, store.read<Long>("long"))
        assertEquals(1.5f, store.read<Float>("float"))

        store.write("text", null as String?)
        assertEquals("", store.read<String>("text"))
    }

    @Test
    fun `saving without a keystore answers no and leaves nothing behind`() {
        Prefs.init(app)

        assertFalse(Prefs.saveLastConfig("PrivateKey = hunter2", Prefs.lastConfigRevision()))

        val leaks = File(app.applicationInfo.dataDir).walkTopDown()
            .filter { it.isFile }
            .filter { String(it.readBytes(), Charsets.ISO_8859_1).contains("hunter2") }
            .toList()
        assertEquals(emptyList<File>(), leaks)
    }

    @Test
    fun `saving with a key seals the record`() {
        Prefs.init(app) { key }

        assertTrue(Prefs.saveLastConfig("{config}", Prefs.lastConfigRevision()))

        assertEquals("{config}", sealedRecordReader())
        assertEquals("{config}", Prefs.openLastConfig())
    }

    @Test
    fun `the writes of two engines and the screen do not touch each other`() {
        Prefs.init(app)

        Prefs.engine("AwgService").write("dualPath.linkMtu.WIFI", 1500)
        Prefs.engine("XrayService").write("dualPath.linkMtu.WIFI", 1280)
        Prefs.ui.write("SAVE_LOGS", true)

        assertEquals(1500, prefs("io.verqis.client.prefs.AwgService").getInt("dualPath.linkMtu.WIFI", 0))
        assertEquals(1280, prefs("io.verqis.client.prefs.XrayService").getInt("dualPath.linkMtu.WIFI", 0))
        assertFalse(prefs("io.verqis.client.prefs.AwgService").contains("SAVE_LOGS"))
        assertTrue(prefs("io.verqis.client.prefs.ui").getBoolean("SAVE_LOGS", false))
    }

    @Test
    fun `values under the former file names are not read`() {
        prefs("org.amnezia.vpn.prefs.ui").edit().putBoolean("SAVE_LOGS", true).commit()
        Prefs.init(app)

        assertFalse(Prefs.ui.read<Boolean>("SAVE_LOGS"))
    }

    @Test
    fun `before initialization reads answer defaults and writes do nothing`() {
        Prefs.forget()

        assertFalse(Prefs.ui.read<Boolean>("SAVE_LOGS"))
        Prefs.ui.write("SAVE_LOGS", true)
        Prefs.engine("AwgService").write("x", 1)
        assertEquals("", Prefs.openLastConfig())
        assertFalse(Prefs.saveLastConfig("x", Prefs.lastConfigRevision()))
    }
}
