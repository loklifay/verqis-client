import androidx.datastore.dataStoreFile
import io.verqis.client.ExternalControl
import io.verqis.client.ProtoStore
import java.io.File
import java.io.IOException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.protobuf.ProtoBuf
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.shadows.ShadowLog

@RunWith(RobolectricTestRunner::class)
class ProtoStoreTest {

    private val on = ExternalControl(enabled = true, secret = "AbCdEf0123456789")

    private val name = "test_external_control.pb"

    private fun store() = ProtoStore(name, ExternalControl.disabled, ExternalControl.serializer(), "test")
        .apply { init(RuntimeEnvironment.getApplication()) }

    @OptIn(ExperimentalSerializationApi::class)
    private fun onDisk(): ExternalControl? = RuntimeEnvironment.getApplication().dataStoreFile(name)
        .takeIf { it.exists() }
        ?.let { ProtoBuf.decodeFromByteArray(ExternalControl.serializer(), it.readBytes()) }

    @OptIn(ExperimentalSerializationApi::class)
    private fun encoded(document: ExternalControl): ByteArray = ProtoBuf.encodeToByteArray(ExternalControl.serializer(), document)

    /** A directory where the file should be: every read of it fails until it is gone. */
    private fun unreadable(): File = RuntimeEnvironment.getApplication().dataStoreFile(name).apply { mkdirs() }

    @Test
    fun `a watch reads again after a failed read and shows no default meanwhile`() = runBlocking {
        val blocked = unreadable()
        val store = store()
        val first = async(Dispatchers.IO) { withTimeout(10_000) { store.dataFlow().first() } }

        withTimeout(10_000) {
            while (ShadowLog.getLogsForTag("test").none { "reading again" in it.msg }) delay(5)
        }
        val written = File(blocked.parentFile, "$name.next").apply { writeBytes(encoded(on)) }
        blocked.delete()
        assertTrue(written.renameTo(blocked))

        assertEquals(on, first.await())
    }

    @Test
    fun `a single answer that cannot be read is a failure, not the default`() = runBlocking {
        unreadable()
        val store = store()

        assertTrue(runCatching { store.getOrThrow() }.exceptionOrNull() is IOException)
        assertEquals(ExternalControl.disabled, store.get())
    }

    @Test
    fun `a failed write leaves the last document as it was`() = runBlocking {
        val store = store()
        assertTrue(store.update { on })

        assertFalse(store.update { throw IOException("No space left on device") })

        assertEquals(on, onDisk())
        assertEquals(on, store.get())
        assertTrue(store.update { it.copy(enabled = false) })
        assertEquals(on.copy(enabled = false), onDisk())
    }
}
