package io.verqis.client

import android.content.ComponentName
import android.content.ContentProvider
import android.content.ContentValues
import android.content.Intent
import android.content.IntentFilter
import android.content.res.AssetFileDescriptor
import android.database.Cursor
import android.net.Uri
import android.os.Bundle
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import io.verqis.client.flutter.FakeMessenger
import io.verqis.client.flutter.IMPORT_CHANNEL
import io.verqis.client.flutter.ImportPlugin
import io.verqis.client.flutter.PluginBindings
import io.verqis.client.flutter.StreamEvent
import io.verqis.client.service.waitUntil
import java.io.ByteArrayInputStream
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.io.InputStream
import java.time.Duration
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.concurrent.thread
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ActivityController

@RunWith(RobolectricTestRunner::class)
internal class ImportReadTest {

    @Test
    fun `the opener is named by label and package, a page by its host`() {
        val labels = mapOf("com.android.chrome" to "Chrome")

        assertEquals(
            "Chrome (com.android.chrome)",
            sourceOf(Uri.parse("android-app://com.android.chrome"), "io.verqis.client", labels::get)
        )
        assertEquals("com.example.notes", sourceOf(Uri.parse("android-app://com.example.notes"), "io.verqis.client", labels::get))
        assertEquals("example.com", sourceOf(Uri.parse("https://example.com/page?x=1"), "io.verqis.client", labels::get))
    }

    @Test
    fun `this app and an opener of no known kind are named by nothing`() {
        assertNull(sourceOf(Uri.parse("android-app://io.verqis.client"), "io.verqis.client") { "Verqis" })
        assertNull(sourceOf(Uri.parse("content://example/x"), "io.verqis.client") { null })
        assertNull(sourceOf(null, "io.verqis.client") { null })
    }

    @Test
    fun `a file within the limit is read whole`() {
        val bytes = ("vpn://" + "a".repeat(5_000)).toByteArray()

        assertArrayEquals(bytes, readLimited(ByteArrayInputStream(bytes), 1024 * 1024))
    }

    @Test
    fun `a file over the limit is not read at all`() {
        assertNull(readLimited(ByteArrayInputStream(ByteArray(1_025)), 1_024))
    }

    @Test
    fun `a file of exactly the limit is read`() {
        val bytes = ByteArray(1_024) { 0x61 }

        assertArrayEquals(bytes, readLimited(ByteArrayInputStream(bytes), 1_024))
    }

    @Test
    fun `binary passes byte for byte`() {
        val bytes = byteArrayOf(0x56, 0x45, 0x52, 0x51, 0x49, 0x53, 0x42, 0x4B, 0x01, 0x00, 0xFF.toByte(), 0x1F)

        assertArrayEquals(bytes, readLimited(ByteArrayInputStream(bytes), 1_024))
    }

    @Test
    fun `an abandoned read blocked on its stream ends at once and closes it`() {
        val reading = CountDownLatch(1)
        val closed = CountDownLatch(1)
        val stalled = object : InputStream() {
            override fun read(): Int {
                reading.countDown()
                closed.await()
                throw IOException("Stream closed")
            }

            override fun close() = closed.countDown()
        }
        val attempt = SharedFileRead { stalled }
        var result: ByteArray? = byteArrayOf()
        val reader = thread { result = attempt.read() }
        assertTrue(reading.await(5, TimeUnit.SECONDS))

        attempt.abandon()
        reader.join(5_000)

        assertFalse(reader.isAlive)
        assertNull(result)
    }

    @Test
    fun `a stream opened after the read was abandoned is closed unread`() {
        val closed = AtomicBoolean()
        val late = object : InputStream() {
            override fun read(): Int = throw AssertionError("an abandoned file is not read")

            override fun close() = closed.set(true)
        }
        var signal: CancellationSignal? = null
        lateinit var attempt: SharedFileRead
        attempt = SharedFileRead {
            signal = it
            attempt.abandon()
            late
        }

        assertNull(attempt.read())
        assertTrue(closed.get())
        assertTrue(signal?.isCanceled == true)
    }
}

/** A provider each test gives its own answers, on the authority the tests share. */
internal class SharedFiles : ContentProvider() {
    override fun onCreate() = true

    override fun openTypedAssetFile(uri: Uri, mimeTypeFilter: String, opts: Bundle?, signal: CancellationSignal?): AssetFileDescriptor {
        val answer = answers[uri] ?: throw FileNotFoundException(uri.toString())
        return AssetFileDescriptor(answer(signal), 0, AssetFileDescriptor.UNKNOWN_LENGTH)
    }

    override fun query(uri: Uri, projection: Array<out String>?, selection: String?, selectionArgs: Array<out String>?, sortOrder: String?): Cursor? = null

    override fun getType(uri: Uri): String? = null

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?) = 0

    override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?) = 0

    companion object {
        const val AUTHORITY = "files.example"

        val answers = ConcurrentHashMap<Uri, (CancellationSignal?) -> ParcelFileDescriptor>()
    }
}

@RunWith(RobolectricTestRunner::class)
internal class ImportQueueTest {

    @Test
    fun `a full queue drops the oldest`() {
        val queue = ImportQueue()
        val heard = mutableListOf<Imported>()

        (1..5).forEach { queue.offer(Imported.Text("link $it")) }
        queue.listen { heard += it }

        assertEquals((2..5).map { Imported.Text("link $it") }, heard)
    }

    @Test
    fun `a listener hears the waiting first and the new at once, and nothing once it left`() {
        val queue = ImportQueue()
        val heard = mutableListOf<Imported>()
        val listener: (Imported) -> Unit = { heard += it }
        queue.offer(Imported.Text("first"))

        queue.listen(listener)
        queue.offer(Imported.Text("second"))
        queue.stopListening(listener)
        queue.offer(Imported.Text("third"))

        assertEquals(listOf(Imported.Text("first"), Imported.Text("second")), heard)
        val next = mutableListOf<Imported>()
        queue.listen { next += it }
        assertEquals(listOf(Imported.Text("third")), next)
    }

    @Test
    fun `what waited reaches Dart first after it subscribes, text as a string and a file as bytes`() {
        val queue = ImportQueue()
        val messenger = FakeMessenger()
        val plugin = ImportPlugin(queue)
        plugin.onAttachedToEngine(PluginBindings.of(RuntimeEnvironment.getApplication(), messenger))
        queue.offer(Imported.Text("vless://cold"))

        messenger.listen(IMPORT_CHANNEL)
        queue.offer(Imported.File(byteArrayOf(1, 2, 3)))

        val events = messenger.events(IMPORT_CHANNEL).map { (it as StreamEvent.Value).value }
        assertEquals(mapOf("text" to "vless://cold", "source" to null, "trusted" to false), events[0])
        assertArrayEquals(byteArrayOf(1, 2, 3), events[1] as ByteArray)

        messenger.cancel(IMPORT_CHANNEL)
        queue.offer(Imported.Text("later"))
        assertEquals(2, messenger.events(IMPORT_CHANNEL).size)
        plugin.onDetachedFromEngine(PluginBindings.of(RuntimeEnvironment.getApplication(), messenger))
    }
}

@RunWith(RobolectricTestRunner::class)
internal class ImportActivityTest {

    private val heard = mutableListOf<Imported>()
    private val listener: (Imported) -> Unit = { heard += it }
    private val app get() = RuntimeEnvironment.getApplication()

    @Before
    fun listen() {
        Robolectric.setupContentProvider(SharedFiles::class.java, SharedFiles.AUTHORITY)
        SharedFiles.answers.clear()
        ImportQueue.process.listen(listener)
        heard.clear()
        val window = ComponentName(app, MainActivity::class.java)
        shadowOf(app.packageManager).addActivityIfNotPresent(window)
        shadowOf(app.packageManager).addIntentFilterForActivity(
            window,
            IntentFilter(Intent.ACTION_MAIN).apply { addCategory(Intent.CATEGORY_LAUNCHER) }
        )
    }

    @After
    fun stopListening() {
        ImportQueue.process.stopListening(listener)
    }

    private fun receive(intent: Intent): ActivityController<ImportActivity> {
        val controller = Robolectric.buildActivity(ImportActivity::class.java, intent).create()
        waitUntil("the screen closed") { controller.get().isFinishing }
        return controller
    }

    /** Robolectric names a referrer of its own, which only the source tests look at. */
    private fun texts(): List<String> = heard.map { (it as Imported.Text).text }

    private fun opened(controller: ActivityController<ImportActivity>): Intent? =
        shadowOf(controller.get()).nextStartedActivity

    private fun provide(uri: Uri, stream: () -> InputStream) {
        SharedFiles.answers[uri] = { descriptorOf(stream().readBytes()) }
    }

    private fun descriptorOf(bytes: ByteArray, onClose: () -> Unit = {}): ParcelFileDescriptor {
        val file = File.createTempFile("shared", null, app.cacheDir).apply { writeBytes(bytes) }
        return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY, Handler(Looper.getMainLooper())) { onClose() }
    }

    @Test
    fun `a link keeps its case byte for byte and opens the app`() {
        val controller = receive(Intent(Intent.ACTION_VIEW, Uri.parse("vpn://AbCdEf_-")))

        assertEquals(listOf("vpn://AbCdEf_-"), texts())
        val launcher = app.packageManager.getLaunchIntentForPackage(app.packageName)?.component
        assertNotNull(launcher)
        assertEquals(launcher, opened(controller)?.component)
    }

    @Test
    fun `a link carries who opened it and not what the sender wrote in its place`() {
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse("verqis://connect"))
            .putExtra(Intent.EXTRA_REFERRER, Uri.parse("android-app://com.example.notes"))
            .putExtra("io.verqis.client.import.source", "Verqis itself")

        receive(intent)

        assertEquals(listOf(Imported.Text("verqis://connect", source = "com.example.notes")), heard)
    }

    @Test
    fun `a link from outside is never trusted`() {
        receive(Intent(Intent.ACTION_VIEW, Uri.parse("verqis://server/a")).putExtra("trusted", true))

        assertEquals(listOf(false), heard.map { (it as Imported.Text).trusted })
    }

    @Test
    fun `a backup file arrives as bytes of the same length`() {
        val uri = Uri.parse("content://files.example/x.backup")
        val bytes = ByteArray(2 * 1024 * 1024) { (it % 251).toByte() }
        provide(uri) { ByteArrayInputStream(bytes) }

        receive(Intent(Intent.ACTION_VIEW, uri))

        val file = heard.single() as Imported.File
        assertArrayEquals(bytes, file.bytes)
    }

    @Test
    fun `a file path is refused`() {
        val controller = receive(Intent(Intent.ACTION_VIEW, Uri.parse("file:///data/data/io.verqis.client/files/x.vpn")))

        assertTrue(heard.isEmpty())
        assertNull(opened(controller))
    }

    @Test
    fun `shared text is taken unless blank`() {
        val blank = receive(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, "  "))
        assertTrue(heard.isEmpty())
        assertNull(opened(blank))

        receive(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, "vpn://x"))
        assertEquals(listOf("vpn://x"), texts())
    }

    @Test
    fun `a file shared as text with parameters is read from its stream`() {
        val uri = Uri.parse("content://files.example/wg0.conf")
        provide(uri) { ByteArrayInputStream("[Interface]".toByteArray()) }

        receive(Intent(Intent.ACTION_SEND).setType("text/plain; charset=utf-8").putExtra(Intent.EXTRA_STREAM, uri))

        assertEquals("[Interface]", String((heard.single() as Imported.File).bytes))
    }

    @Test
    fun `a binary share is read from its stream and other types are ignored`() {
        val uri = Uri.parse("content://files.example/x.vpn")
        provide(uri) { ByteArrayInputStream(byteArrayOf(9)) }

        receive(Intent(Intent.ACTION_SEND).setType("image/png").putExtra(Intent.EXTRA_STREAM, uri))
        assertTrue(heard.isEmpty())

        receive(Intent(Intent.ACTION_SEND).setType("application/octet-stream").putExtra(Intent.EXTRA_STREAM, uri))
        assertArrayEquals(byteArrayOf(9), (heard.single() as Imported.File).bytes)
    }

    @Test
    fun `a provider that refuses is logged and nothing is handed over`() {
        val uri = Uri.parse("content://files.example/secret.vpn")
        provide(uri) { throw SecurityException("Permission denial: content://files.example/secret.vpn") }

        val controller = receive(Intent(Intent.ACTION_VIEW, uri))

        assertTrue(heard.isEmpty())
        assertNull(opened(controller))
    }

    @Test
    fun `an empty file is dropped`() {
        val uri = Uri.parse("content://files.example/empty.vpn")
        provide(uri) { ByteArrayInputStream(ByteArray(0)) }

        receive(Intent(Intent.ACTION_VIEW, uri))

        assertTrue(heard.isEmpty())
    }

    @Test
    fun `an intent arriving while one is read is not lost`() {
        val slow = Uri.parse("content://files.example/slow.vpn")
        val gate = java.util.concurrent.CountDownLatch(1)
        provide(slow) {
            gate.await()
            ByteArrayInputStream(byteArrayOf(1))
        }
        val controller = Robolectric.buildActivity(ImportActivity::class.java, Intent(Intent.ACTION_VIEW, slow)).create()

        controller.newIntent(Intent(Intent.ACTION_VIEW, Uri.parse("vless://second")))
        assertFalse("the first is still being read", controller.get().isFinishing)
        gate.countDown()
        waitUntil("the screen closed") { controller.get().isFinishing }

        assertEquals(2, heard.size)
    }

    @Test
    fun `a screen closed while the provider opens cancels the open, and another file imports after it`() {
        val stuck = Uri.parse("content://files.example/stuck.vpn")
        val cancelled = CountDownLatch(1)
        SharedFiles.answers[stuck] = { signal ->
            val heardCancel = CountDownLatch(1)
            signal?.setOnCancelListener { heardCancel.countDown() }
            heardCancel.await(10, TimeUnit.SECONDS)
            if (signal?.isCanceled == true) cancelled.countDown()
            throw FileNotFoundException("cancelled")
        }
        val controller = Robolectric.buildActivity(ImportActivity::class.java, Intent(Intent.ACTION_VIEW, stuck)).setup()

        controller.pause().stop().destroy()

        assertTrue("the provider heard the cancellation", cancelled.await(5, TimeUnit.SECONDS))
        val next = Uri.parse("content://files.example/next.vpn")
        provide(next) { ByteArrayInputStream(byteArrayOf(7)) }
        receive(Intent(Intent.ACTION_VIEW, next))
        assertArrayEquals(byteArrayOf(7), (heard.single() as Imported.File).bytes)
    }

    @Test
    fun `a provider that never answers is given up at the deadline and what it opens late is closed`() {
        val slow = Uri.parse("content://files.example/never.vpn")
        val gate = CountDownLatch(1)
        val closed = CountDownLatch(1)
        SharedFiles.answers[slow] = {
            gate.await()
            descriptorOf(byteArrayOf(1)) { closed.countDown() }
        }
        val controller = Robolectric.buildActivity(ImportActivity::class.java, Intent(Intent.ACTION_VIEW, slow)).create()

        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(IMPORT_DEADLINE_MILLIS))
        assertTrue(controller.get().isFinishing)
        gate.countDown()
        waitUntil("the file closed") { closed.count == 0L }

        assertTrue(heard.isEmpty())
    }

    @Test
    fun `files still read when the screen is recreated arrive once each`() {
        val gate = java.util.concurrent.CountDownLatch(1)
        val first = Uri.parse("content://files.example/first.vpn")
        val second = Uri.parse("content://files.example/second.vpn")
        provide(first) {
            gate.await()
            ByteArrayInputStream(byteArrayOf(1))
        }
        provide(second) {
            gate.await()
            ByteArrayInputStream(byteArrayOf(2))
        }
        val controller = Robolectric.buildActivity(ImportActivity::class.java, Intent(Intent.ACTION_VIEW, first)).setup()
        controller.newIntent(Intent(Intent.ACTION_VIEW, second))

        controller.recreate()
        gate.countDown()
        waitUntil("the screen closed") { controller.get().isFinishing }
        waitUntil("both files heard") { heard.size >= 2 }
        Thread.sleep(200)
        shadowOf(Looper.getMainLooper()).idle()

        assertEquals(listOf(1.toByte(), 2.toByte()), heard.map { (it as Imported.File).bytes.single() }.sorted())
    }

    @Test
    fun `a file delivered between the saved state and the new screen is not delivered again`() {
        val firstGate = CountDownLatch(1)
        val secondGate = CountDownLatch(1)
        val first = Uri.parse("content://files.example/early.vpn")
        val second = Uri.parse("content://files.example/late.vpn")
        provide(first) {
            firstGate.await()
            ByteArrayInputStream(byteArrayOf(1))
        }
        provide(second) {
            secondGate.await()
            ByteArrayInputStream(byteArrayOf(2))
        }
        val controller = Robolectric.buildActivity(ImportActivity::class.java, Intent(Intent.ACTION_VIEW, first)).setup()
        controller.newIntent(Intent(Intent.ACTION_VIEW, second))
        val saved = Bundle()
        controller.pause().stop().saveInstanceState(saved)

        firstGate.countDown()
        waitUntil("the import") { heard.size == 1 }
        controller.destroy()
        val recreated = Robolectric.buildActivity(ImportActivity::class.java, Intent(Intent.ACTION_VIEW, first)).create(saved)
        secondGate.countDown()
        waitUntil("the recreated screen closed") { recreated.get().isFinishing }
        waitUntil("both files heard") { heard.size >= 2 }
        Thread.sleep(200)
        shadowOf(Looper.getMainLooper()).idle()

        assertEquals(listOf(1.toByte(), 2.toByte()), heard.map { (it as Imported.File).bytes.single() })
    }
}
