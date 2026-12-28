package io.verqis.client.util

import android.content.Context
import android.content.SharedPreferences
import android.os.Looper
import android.util.Log as NativeLog
import java.io.ByteArrayInputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.nio.ByteBuffer
import java.nio.file.Files
import java.nio.file.StandardOpenOption.CREATE_NEW
import java.nio.file.StandardOpenOption.SPARSE
import java.nio.file.StandardOpenOption.WRITE
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.ZoneOffset
import java.util.TimeZone
import java.util.concurrent.CountDownLatch
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowLog

@RunWith(RobolectricTestRunner::class)
class LogTest {

    private val app = RuntimeEnvironment.getApplication()
    private val logs = File(app.cacheDir, "logs")
    private val current = File(logs, "verqisVPN.log")
    private val rotated = File(logs, "verqisVPN.rotate.log")
    private val lock = File(logs, ".lock")
    private val startProcess = Log.startProcess
    private val clock = Log.clock
    private val offThread = Log.offThread
    private val timeZone = TimeZone.getDefault()

    @Before
    fun setUp() {
        Prefs.init(app)
        Log.init(app)
        Log.followSaving(false, 0L, 0L)
        logs.deleteRecursively()
        Failures.clear()
        ShadowLog.clear()
    }

    @After
    fun tearDown() {
        Log.followSaving(false, 0L, 0L)
        Log.flush()
        Log.debugBuild = true
        Log.startProcess = startProcess
        Log.clock = clock
        Log.offThread = offThread
        TimeZone.setDefault(timeZone)
        Failures.clear()
    }

    private fun written(): String = current.readText()

    private fun save() = Log.followSaving(true, 0L, 0L)

    private fun uiPreferences() = app.getSharedPreferences("io.verqis.client.prefs.ui", Context.MODE_PRIVATE)

    @Test
    fun `no directory appears while saving is off`() {
        Log.i("Test", "while saving is off")
        Log.flush()

        assertFalse(logs.exists())
    }

    @Test
    fun `a line reaches the file`() {
        save()

        Log.i("Test", "written to the file")
        Log.flush()

        assertTrue(written().contains("written to the file"))
    }

    @Test
    fun `the directory is recreated after the cache was emptied`() {
        save()
        Log.i("Test", "first")
        Log.flush()

        logs.deleteRecursively()
        Log.i("Test", "after the cache was emptied")
        Log.flush()

        assertTrue(current.exists())
        assertTrue(written().contains("after the cache was emptied"))
    }

    @Test
    fun `a clear with no directory leaves the lock file`() {
        Log.clear()

        assertTrue(lock.exists())
    }

    @Test
    fun `a clear says when a log file outlived it`() {
        rotated.mkdirs()
        File(rotated, "in the way").writeText("x")

        assertFalse(Log.clear())
    }

    @Test
    fun `the lock channel is reopened after its directory was deleted`() {
        Log.clear()
        logs.deleteRecursively()

        Log.clear()

        assertTrue(lock.exists())
    }

    @Test
    fun `addresses keys and links are gone from the file`() {
        save()
        val hidden = listOf(
            "10.8.0.2",
            "192.168.1.0",
            "192.168.1.1",
            "fd42:a91e:5c1d::2",
            "aBcDeFgHiJkLmNoPqRsTuVwXyZ0123456789+/abcde=",
            "vpn.example.org"
        )

        Log.i("Test", "addAddress: 10.8.0.2/32")
        Log.i("Test", "Network changed: wifi 192.168.1.0/24 via 192.168.1.1")
        Log.i("Test", "addDnsServer: fd42:a91e:5c1d::2")
        Log.i("Test", "peer aBcDeFgHiJkLmNoPqRsTuVwXyZ0123456789+/abcde=")
        Log.i("Test", "imported from vless://user@vpn.example.org:443?sni=x")
        Log.flush()

        val text = written()
        hidden.forEach { assertFalse(it, text.contains(it)) }
        assertTrue(text.contains("Network changed: wifi"))
    }

    @Test
    fun `a line with nothing sensitive is written unchanged`() {
        save()

        Log.i("Test", "the tunnel is up on 1420 bytes")
        Log.flush()

        assertTrue(written().contains("the tunnel is up on 1420 bytes"))
    }

    @Test
    fun `a verbose line never reaches the file`() {
        save()

        Log.i("Test", "a line that is kept")
        Log.v("Test", "a line that is not")
        Log.flush()

        assertTrue(written().contains("a line that is kept"))
        assertFalse(written().contains("a line that is not"))
    }

    @Test
    fun `the logcat command without and with a cutoff`() {
        assertEquals(listOf("logcat", "-d", "GoLog:V", "*:W"), logcatCommand(null))
        assertEquals(
            listOf("logcat", "-d", "-T", "09-26 07:35:10.000", "GoLog:V", "*:W"),
            logcatCommand("09-26 07:35:10.000")
        )
    }

    @Test
    fun `the export carries the own log apart from the system part`() {
        save()

        Log.i("Test", "the router is up")
        val logs = Log.collect()

        assertTrue(logs.own.contains("the router is up"))
        assertFalse(logs.system.contains("the router is up"))
        assertTrue(logs.header.contains("Model:"))
        assertEquals(logs.own.toByteArray().size.toLong(), logs.ownBytes)
    }

    @Test
    fun `a debug line goes nowhere in a release build with saving off`() {
        Log.debugBuild = false

        Log.d("Quiet", "a debug line")
        Log.flush()

        assertFalse(current.exists())
        assertTrue(ShadowLog.getLogsForTag("Quiet").isEmpty())
    }

    @Test
    fun `a debug line goes to both places with saving on in a release build`() {
        Log.debugBuild = false
        save()

        Log.d("Quiet", "a debug line")
        Log.flush()

        assertTrue(written().contains("a debug line"))
        assertEquals("a debug line", ShadowLog.getLogsForTag("Quiet").single().msg)
    }

    @Test
    fun `a verbose line reaches logcat only in a debug build`() {
        Log.v("Quiet", "only in debug")
        Log.flush()
        assertEquals("only in debug", ShadowLog.getLogsForTag("Quiet").single().msg)

        ShadowLog.clear()
        Log.debugBuild = false
        Log.v("Quiet", "only in debug")
        Log.flush()
        assertTrue(ShadowLog.getLogsForTag("Quiet").isEmpty())
    }

    @Test
    fun `info warnings and errors reach logcat with saving off`() {
        Log.i("Loud", "info")
        Log.w("Loud", "warn")
        Log.e("Loud", "error")
        Log.flush()

        assertEquals(listOf("info", "warn", "error"), ShadowLog.getLogsForTag("Loud").map { it.msg })
    }

    @Test
    fun `an absent value is written as null`() {
        Log.i("Loud", null)
        Log.flush()

        assertEquals("null", ShadowLog.getLogsForTag("Loud").single().msg)
    }

    @Test
    fun `logcat gets the redacted text and the tag is left alone`() {
        Log.i("198.51.100.7", "from 198.51.100.7")
        Log.flush()

        val line = ShadowLog.getLogsForTag("198.51.100.7").single()
        assertFalse(line.msg.contains("198.51.100.7"))
    }

    @Test
    fun `the time on a line is utc whatever the device zone`() {
        TimeZone.setDefault(TimeZone.getTimeZone("Asia/Tokyo"))
        Log.clock = { 1_699_452_207_512L }
        save()

        Log.i("Test", "a line")
        Log.flush()

        assertTrue(written(), written().startsWith("11-08 14:03:27.512Z "))
    }

    @Test
    fun `a line has its fields in order`() {
        save()

        Thread({ Log.i("Engine", "the tunnel is up") }, "tunnel-thread").apply {
            start()
            join()
        }
        Log.flush()

        val format = Regex("""^\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3}Z \d+ \d+ I \[tunnel-thread] Engine: the tunnel is up$""")
        assertTrue(written(), format.matches(written().trimEnd('\n')))
    }

    @Test
    fun `a message with line breaks is written as it is`() {
        save()

        Log.i("Test", "first\nsecond")
        Log.flush()

        val lines = written().trimEnd('\n').split('\n')
        assertEquals(2, lines.size)
        assertEquals("second", lines[1])
    }

    @Test
    fun `lines keep their call order`() {
        save()

        repeat(200) { Log.i("Test", "line-$it") }
        Log.flush()

        val numbers = written().lines().filter { it.isNotEmpty() }.map { it.substringAfterLast('-').toInt() }
        assertEquals((0 until 200).toList(), numbers)
    }

    @Test
    fun `an oversized file is rotated over the previous one and the export reads rotated first`() {
        logs.mkdirs()
        rotated.writeText("the previous rotation")
        current.writeText("x".repeat(1_048_577))
        save()

        Log.i("Test", "a fresh line")
        Log.flush()

        assertTrue(rotated.readText().startsWith("xxx"))
        assertFalse(rotated.readText().contains("the previous rotation"))
        assertTrue(written().contains("a fresh line"))
        assertFalse(written().contains("xxx"))
        val own = Log.collect().own
        assertTrue(own.indexOf("xxx") < own.indexOf("a fresh line"))
    }

    @Test
    fun `an empty export is three empty parts`() {
        Log.startProcess = { FakeProcess(ByteArrayInputStream(ByteArray(0))) }

        assertEquals(CollectedLogs("", "", ""), Log.collect())
    }

    @Test
    fun `a blank export is three empty parts`() {
        logs.mkdirs()
        current.writeText("  \n")
        Log.startProcess = { FakeProcess(ByteArrayInputStream("\n\t".toByteArray())) }

        assertEquals(CollectedLogs("", "", ""), Log.collect())
    }

    @Test
    fun `a clear drops files and the failure ring and changes the alias key`() {
        Log.clock = { 1_699_452_207_512L }
        save()
        Log.i("Test", "from 198.51.100.7")
        Log.flush()
        logs.mkdirs()
        rotated.writeText("rotated")
        val before = alias(written())
        Failures.record(Unexpected.BINDING_DIED)

        Log.clear()

        assertFalse(current.exists())
        assertFalse(rotated.exists())
        assertTrue(Failures.kept().isEmpty())
        assertEquals(Log.clock().toString(), Prefs.ui.read<String>(Prefs.LOGCAT_SINCE))
        Log.i("Test", "from 198.51.100.7")
        Log.flush()
        assertNotEquals(before, alias(written()))
    }

    private fun alias(text: String): String =
        checkNotNull(Regex("""<ip:[0-9a-f]{6}>""").find(text)) { text }.value

    @Test
    fun `the export after a clear cuts at the same moment in another time zone`() {
        Log.clock = { LocalDateTime.of(2026, 12, 31, 22, 30).toInstant(ZoneOffset.UTC).toEpochMilli() }
        TimeZone.setDefault(TimeZone.getTimeZone("UTC"))
        var command: List<String>? = null
        Log.startProcess = {
            command = it
            FakeProcess(ByteArrayInputStream(ByteArray(0)))
        }
        Log.clear()

        TimeZone.setDefault(TimeZone.getTimeZone("Europe/Moscow"))
        Log.collect()
        assertEquals(listOf("logcat", "-d", "-T", "2027-01-01 01:30:00.000", "GoLog:V", "*:W"), command)

        TimeZone.setDefault(TimeZone.getTimeZone("UTC"))
        Log.collect()
        assertEquals(listOf("logcat", "-d", "-T", "2026-12-31 22:30:00.000", "GoLog:V", "*:W"), command)
    }

    private val november = LocalDateTime.of(2026, 11, 8, 12, 0).atZone(ZoneOffset.UTC)

    @Test
    fun `a cutoff with a year is passed through`() {
        assertEquals("2025-09-26 07:35:10.000", logcatCutoff("2025-09-26 07:35:10.000", november))
    }

    @Test
    fun `no stored cutoff means none`() {
        assertNull(logcatCutoff("", november))
    }

    @Test
    fun `an old cutoff takes the current year`() {
        assertEquals("2026-09-26 07:35:10.000", logcatCutoff("09-26 07:35:10.000", november))
    }

    @Test
    fun `an old cutoff that would be in the future takes the previous year`() {
        val afterNewYear = LocalDateTime.of(2027, 1, 1, 0, 10).atZone(ZoneOffset.UTC)

        assertEquals("2026-12-31 23:59:00.000", logcatCutoff("12-31 23:59:00.000", afterNewYear))
    }

    @Test
    fun `an unreadable old cutoff means none`() {
        assertNull(logcatCutoff("99-99 99:99:99.999", november))
    }

    @Test
    fun `the export reads an old cutoff with its year`() {
        Log.clock = { LocalDateTime.of(2026, 11, 8, 12, 0).atZone(ZoneId.systemDefault()).toInstant().toEpochMilli() }
        Prefs.ui.write(Prefs.LOGCAT_SINCE, "09-26 07:35:10.000")
        var command: List<String>? = null
        Log.startProcess = {
            command = it
            FakeProcess(ByteArrayInputStream(ByteArray(0)))
        }

        Log.collect()

        assertEquals(listOf("logcat", "-d", "-T", "2026-09-26 07:35:10.000", "GoLog:V", "*:W"), command)
    }

    @Test
    fun `init applies a stored saving flag`() {
        uiPreferences().edit().putBoolean("SAVE_LOGS", true).commit()

        Prefs.init(app)
        Log.init(app)

        assertTrue(Log.isSaving)
    }

    @Test
    fun `a follower writes the shared file and stores nothing`() {
        Log.followSaving(true, 0L, 0L)

        Log.i("Test", "from a follower")
        Log.flush()

        assertTrue(written().contains("from a follower"))
        assertFalse(uiPreferences().contains("SAVE_LOGS"))
        assertTrue(Log.isSaving)
    }

    @Test
    fun `a process stops writing once the deadline passed`() {
        Log.clock = { 1_000L }
        Log.followSaving(true, 2_000L, 0L)
        Log.i("Test", "before the deadline")

        Log.clock = { 2_000L }
        Log.i("Test", "after the deadline")
        Log.flush()

        assertTrue(written().contains("before the deadline"))
        assertFalse(written().contains("after the deadline"))
        assertFalse(Log.isSaving)
    }

    @Test
    fun `init keeps to the deadline the screen stored`() {
        uiPreferences().edit().putBoolean("SAVE_LOGS", true).putLong("SAVE_LOGS_UNTIL", 2_000L).commit()
        Log.clock = { 3_000L }

        Prefs.init(app)
        Log.init(app)

        assertFalse(Log.isSaving)
    }

    @Test
    fun `a switch off after the deadline survives a restart`() {
        Log.clock = { 1_000L }
        Log.setSaving(true, 2_000L, 0L)
        Log.clock = { 2_000L }
        Log.i("Test", "after the deadline")
        Log.setSaving(false, 0L, 0L)

        Prefs.init(app)
        Log.init(app)
        Log.i("Test", "after the restart")
        Log.flush()

        assertFalse(Log.isSaving)
        assertFalse(current.exists() && written().contains("after the restart"))
    }

    @Test
    fun `the owner stores the deadline beside the switch`() {
        Log.setSaving(true, 5_000L, 0L)

        assertEquals(5_000L, uiPreferences().getLong("SAVE_LOGS_UNTIL", 0L))
    }

    @Test
    fun `the owner stores the limit and trims what a larger one left`() {
        Log.offThread = { it() }
        logs.mkdirs()
        rotated.writeText("old line\n".repeat(200))
        current.writeText("new line\n".repeat(200))

        Log.setSaving(true, 0L, 1_000L)

        assertEquals(1_000L, uiPreferences().getLong("SAVE_LOGS_LIMIT", 0L))
        assertFalse(current.exists())
        assertTrue(rotated.length() <= 500L)
        assertTrue(rotated.readText().startsWith("new line\n"))
    }

    @Test
    fun `init trims a file an older build left far past the limit`() {
        Log.offThread = { it() }
        logs.mkdirs()
        val end = "\nnewest line\n".toByteArray()
        Files.newByteChannel(current.toPath(), CREATE_NEW, WRITE, SPARSE).use { channel ->
            channel.position(500L * 1024 * 1024 - end.size)
            channel.write(ByteBuffer.wrap(end))
        }

        Log.init(app)

        assertFalse(current.exists())
        assertTrue(rotated.length() <= 1_048_576L)
        assertEquals("newest line\n", rotated.readText())
    }

    @Test
    fun `a follower rotates within the limit it was told`() {
        Log.followSaving(true, 0L, 1_000L)

        repeat(200) { Log.i("Test", "line $it") }
        Log.flush()

        assertTrue(rotated.exists())
        assertFalse(uiPreferences().contains("SAVE_LOGS_LIMIT"))
    }

    @Test
    fun `init keeps to the limit the screen stored`() {
        uiPreferences().edit().putBoolean("SAVE_LOGS", true).putLong("SAVE_LOGS_LIMIT", 1_000L).commit()

        Prefs.init(app)
        Log.init(app)
        repeat(200) { Log.i("Test", "line $it") }
        Log.flush()

        assertTrue(rotated.exists())
    }

    @Test
    fun `the owner persists a change once and only a change`() {
        val changed = mutableListOf<String?>()
        val listener = SharedPreferences.OnSharedPreferenceChangeListener { _, key -> changed += key }
        Log.setSaving(true, 0L, 0L)
        shadowOf(Looper.getMainLooper()).idle()
        uiPreferences().registerOnSharedPreferenceChangeListener(listener)

        Log.setSaving(true, 0L, 0L)
        shadowOf(Looper.getMainLooper()).idle()
        assertTrue(uiPreferences().getBoolean("SAVE_LOGS", false))
        assertTrue(changed.isEmpty())

        Log.setSaving(false, 0L, 0L)
        shadowOf(Looper.getMainLooper()).idle()
        assertEquals(listOf<String?>("SAVE_LOGS"), changed)
    }

    @Test
    fun `saving stays off when the directory cannot be created`() {
        app.cacheDir.mkdirs()
        logs.writeText("a file in the way")

        Log.setSaving(true, 0L, 0L)

        assertFalse(Log.isSaving)
        assertFalse(uiPreferences().contains("SAVE_LOGS"))
        logs.delete()
    }

    @Test
    fun `a line is dropped quietly when the directory cannot be created`() {
        save()
        Log.flush()
        logs.deleteRecursively()
        logs.writeText("a file in the way")

        Log.i("Test", "cannot be written")
        Log.flush()

        assertEquals("a file in the way", logs.readText())
        logs.delete()
    }

    @Test
    fun `an unexpected failure is logged as an error and kept in the ring`() {
        save()

        Log.unexpected("Test", Unexpected.BINDING_DIED, "binding died")
        Log.flush()

        assertTrue(written().contains(" E [") && written().contains("binding died"))
        assertEquals(Unexpected.BINDING_DIED.kind, Failures.kept().single().kind)
    }

    @Test
    fun `an unexpected failure is kept even with saving off`() {
        Log.unexpected("Test", Unexpected.BIND_REFUSED, "refused")
        Log.flush()

        assertEquals(1, Failures.total())
        assertFalse(current.exists())
    }

    @Test
    fun `a fatal line reaches logcat through wtf with saving off`() {
        Log.f("Fatal", "from 198.51.100.7")

        val line = ShadowLog.getLogsForTag("Fatal").single()
        assertEquals(NativeLog.ASSERT, line.type)
        assertFalse(line.msg.contains("198.51.100.7"))
    }

    @Test
    fun `a fatal line is on disk before the wtf call returns`() {
        save()

        Log.f("Fatal", "last words")

        assertTrue(written().contains(" F [") && written().contains("last words"))
    }

    @Test
    fun `the system part is redacted`() {
        Log.startProcess = { FakeProcess(ByteArrayInputStream("from 198.51.100.7".toByteArray())) }

        val system = Log.collect().system

        assertFalse(system.contains("198.51.100.7"))
        assertTrue(system.contains("from "))
    }

    @Test
    fun `a dump that does not start becomes the system part`() {
        Log.startProcess = { throw IOException("no such program") }

        assertTrue(Log.collect().system.contains("no such program"))
    }

    @Test
    fun `a dump that cannot be read becomes the system part and the process dies`() {
        val process = FakeProcess(object : InputStream() {
            override fun read(): Int = throw IOException("stream failed")
        })
        Log.startProcess = { process }

        assertTrue(Log.collect().system.contains("stream failed"))
        assertTrue(process.destroyed)
    }

    @Test
    fun `an interrupted export has an empty system part and keeps the interrupt`() {
        val process = FakeProcess(HangingStream())
        Log.startProcess = {
            Thread.currentThread().interrupt()
            process
        }

        val logs = Log.collect()

        assertEquals("", logs.system)
        assertTrue(Thread.interrupted())
        assertTrue(process.destroyed)
    }

    @Test
    fun `a dump that never ends is cut off and the process killed`() {
        val process = FakeProcess(PartialStream("from 198.51.100.7\n"))
        Log.startProcess = { process }

        val system = Log.collect().system

        assertFalse(system.contains("198.51.100.7"))
        assertTrue(system.contains("did not finish"))
        assertTrue(process.destroyedForcibly)
    }

    @Test
    fun `before initialization logcat works and the file operations answer empty`() {
        Log.forget()
        Prefs.forget()

        Log.i("Early", "still goes to logcat")
        Log.flush()
        Log.clear()

        assertEquals("still goes to logcat", ShadowLog.getLogsForTag("Early").single().msg)
        assertEquals(CollectedLogs("", "", ""), Log.collect())
        assertFalse(logs.exists())
    }

    private class FakeProcess(private val output: InputStream) : java.lang.Process() {
        @Volatile
        var destroyed = false

        @Volatile
        var destroyedForcibly = false

        override fun getOutputStream(): OutputStream = OutputStream.nullOutputStream()
        override fun getInputStream(): InputStream = output
        override fun getErrorStream(): InputStream = InputStream.nullInputStream()
        override fun waitFor(): Int = 0
        override fun exitValue(): Int = 0

        override fun destroy() {
            destroyed = true
            (output as? HangingStream)?.release()
        }

        override fun destroyForcibly(): java.lang.Process {
            destroyedForcibly = true
            destroy()
            return this
        }
    }

    private open class HangingStream : InputStream() {
        private val released = CountDownLatch(1)

        fun release() = released.countDown()

        override fun read(): Int {
            released.await()
            return -1
        }
    }

    private class PartialStream(text: String) : HangingStream() {
        private val bytes = text.toByteArray()
        private var position = 0

        override fun read(): Int = if (position < bytes.size) bytes[position++].toInt() else super.read()

        override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
            if (position < bytes.size) {
                val count = minOf(length, bytes.size - position)
                System.arraycopy(bytes, position, buffer, offset, count)
                position += count
                return count
            }
            return super.read(buffer, offset, length)
        }
    }

    @Test
    fun `a deadline read before a new choice does not end what the choice turned on`() {
        Log.clock = { 1_000L }
        Log.followSaving(true, 2_000L, 0L)
        var chosen = false
        Log.clock = {
            if (!chosen) {
                chosen = true
                Log.followSaving(true, 9_000L, 0L)
            }
            3_000L
        }

        Log.i("Test", "over the old deadline")
        Log.i("Test", "under the new one")
        Log.flush()

        assertTrue(Log.isSaving)
        assertTrue(written().contains("under the new one"))
    }
}
