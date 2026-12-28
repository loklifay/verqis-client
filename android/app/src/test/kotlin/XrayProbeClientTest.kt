import android.content.ComponentName
import android.content.ContextWrapper
import android.content.Intent
import android.content.ServiceConnection
import android.os.Handler
import android.os.Looper
import android.os.Messenger
import io.verqis.client.QUESTION_CANCEL
import io.verqis.client.QUESTION_PROBE
import io.verqis.client.XrayProbeService
import io.verqis.client.service.ChannelKeys
import io.verqis.client.flutter.XrayProbeClient
import java.time.Duration
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.launch
import io.verqis.client.flutter.pigeon.FlutterError
import io.verqis.client.protocol.ErrorCode
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf

/** The probe process is a binder that takes questions and never answers them. */
@RunWith(RobolectricTestRunner::class)
class XrayProbeClientTest {

    private val application = RuntimeEnvironment.getApplication()
    private val client = XrayProbeClient(application, probeMargin = 50, validateDeadline = 50)
    private val asked = mutableListOf<Pair<Int, Int>>()
    private val received get() = asked.size

    private fun muteProcess() {
        val mute = Messenger(Handler(Looper.getMainLooper()) { message ->
            asked += message.what to message.data.getInt(ChannelKeys.PROBE_REQUEST)
            true
        })
        shadowOf(application).setComponentNameAndServiceForBindService(
            ComponentName(application, XrayProbeService::class.java),
            mute.binder
        )
    }

    /** The question's deadline runs on the main looper, as in the app. */
    private fun probeFor(
        idle: Duration,
        documents: Int = 1,
        atOnce: Int = 8,
        asking: XrayProbeClient = client,
        batch: Long? = null
    ): () -> Throwable? {
        var failure: Throwable? = null
        MainScope().launch {
            failure = runCatching { asking.probe(List(documents) { "{}" }, 10, atOnce, freezeHost = null, batch = batch) }.exceptionOrNull()
        }
        shadowOf(Looper.getMainLooper()).idleFor(idle)
        return { failure }
    }

    @Test
    fun `an overdue answer ends the question as the service being unavailable`() {
        muteProcess()

        val failure = probeFor(Duration.ofSeconds(1))()

        assertTrue(failure is FlutterError && failure.code == ErrorCode.SERVICE_UNAVAILABLE.wire)
    }

    @Test
    fun `a batch wider than the cores raised apart is given their waves`() {
        muteProcess()
        val wide = XrayProbeClient(application, probeMargin = 50, validateDeadline = 50, mostAtOnce = 64)

        val failure = probeFor(Duration.ofMillis(65), documents = 16, atOnce = 16, asking = wide)
        assertNull(failure())
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(10))

        assertTrue(failure().let { it is FlutterError && it.code == ErrorCode.SERVICE_UNAVAILABLE.wire })
    }

    @Test
    fun `an overdue batch is cancelled by its number and its neighbour still waits`() {
        muteProcess()

        val neighbour = probeFor(Duration.ZERO, documents = 16)
        val overdue = probeFor(Duration.ofMillis(65))

        assertTrue(overdue() is FlutterError)
        assertNull(neighbour())
        val (first, second) = asked.take(2).map { it.second }
        assertEquals(listOf(QUESTION_PROBE to first, QUESTION_PROBE to second, QUESTION_CANCEL to second), asked)
        assertTrue(shadowOf(application).unboundServiceConnections.isEmpty())
    }

    @Test
    fun `the caller cancels its own batch at once and in the process, and no other`() {
        muteProcess()

        val cancelled = probeFor(Duration.ZERO, batch = 6)
        val kept = probeFor(Duration.ZERO, batch = 7)
        client.cancel(6)
        client.cancel(8)
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ZERO)

        assertTrue(cancelled() is FlutterError)
        assertNull(kept())
        val (sixth, _) = asked.take(2).map { it.second }
        assertEquals(QUESTION_CANCEL to sixth, asked.drop(2).single())
    }

    @Test
    fun `a batch cancelled before the process is bound never reaches it`() {
        var connection: ServiceConnection? = null
        val slow = object : ContextWrapper(application) {
            override fun bindService(service: Intent, conn: ServiceConnection, flags: Int): Boolean {
                connection = conn
                return true
            }
        }
        val process = Messenger(Handler(Looper.getMainLooper()) { message ->
            asked += message.what to message.data.getInt(ChannelKeys.PROBE_REQUEST)
            true
        })
        val waiting = XrayProbeClient(slow, probeMargin = 5_000)
        val cancelled = probeFor(Duration.ZERO, asking = waiting, batch = 6)
        val kept = probeFor(Duration.ZERO, asking = waiting, batch = 7)

        waiting.cancel(6)
        checkNotNull(connection).onServiceConnected(ComponentName(application, XrayProbeService::class.java), process.binder)
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ZERO)

        assertTrue(cancelled() is FlutterError)
        assertNull(kept())
        assertEquals(listOf(QUESTION_PROBE), asked.map { it.first })
    }
}
