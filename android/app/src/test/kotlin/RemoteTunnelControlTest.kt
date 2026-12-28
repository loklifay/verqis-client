import android.app.ActivityManager
import android.app.ActivityManager.RunningAppProcessInfo
import android.content.ComponentName
import android.content.ContextWrapper
import android.content.Intent
import android.net.VpnManager
import androidx.datastore.dataStoreFile
import io.verqis.client.Ikev2Service
import io.verqis.client.RemoteOutcome
import io.verqis.client.RemoteTunnelControl
import io.verqis.client.WIDGET_STATE_GRACE_MILLIS
import io.verqis.client.service.startOrigin
import java.io.File
import java.io.IOException
import java.time.Duration
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.protobuf.ProtoBuf
import io.verqis.client.service.MemoryRecord
import io.verqis.client.service.ServiceOwner
import io.verqis.client.service.TunnelActions
import io.verqis.client.service.TunnelExtras
import io.verqis.client.service.TunnelFamily
import io.verqis.client.service.TunnelStateDocument
import io.verqis.client.service.TunnelStateFile
import io.verqis.client.protocol.TunnelState
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowSystemClock
import org.robolectric.shadows.ShadowVpnManager
import org.robolectric.shadows.ShadowVpnService

/** No process of the tunnel runs here unless a test names one, so every written state outlives its writer. */
@RunWith(RobolectricTestRunner::class)
class RemoteTunnelControlTest {

    private val control get() = RemoteTunnelControl(RuntimeEnvironment.getApplication())

    private fun written(
        state: TunnelState,
        serverName: String? = "Test",
        proxySession: Boolean = false,
        family: TunnelFamily = TunnelFamily.AWG,
        session: Long = 0L
    ) = runBlocking {
        TunnelStateFile.update {
            it.copy(state = state, serverName = serverName, family = family, proxy = proxySession, session = session)
        }
    }

    private fun awgProcessRuns() = processRuns(ServiceOwner.AWG)

    private fun processRuns(owner: ServiceOwner) {
        val app = RuntimeEnvironment.getApplication()
        val process = RunningAppProcessInfo(owner.processName(app), 4242, emptyArray()).apply {
            importance = RunningAppProcessInfo.IMPORTANCE_FOREGROUND_SERVICE
        }
        shadowOf(app.getSystemService(ActivityManager::class.java)).setProcesses(listOf(process))
    }

    /** The system holds the profile up, and no process of the app follows it. */
    private fun systemIkev2Session() {
        val app = RuntimeEnvironment.getApplication()
        checkNotNull(app.getSystemService(VpnManager::class.java)).startProvisionedVpnProfileSession()
        written(TunnelState.CONNECTED, family = TunnelFamily.IKEV2)
        ShadowSystemClock.advanceBy(Duration.ofMillis(WIDGET_STATE_GRACE_MILLIS + 1))
    }

    @After
    fun reset() = ShadowVpnManager.reset()

    @Test
    fun `a stop nobody is left to finish settles as down`() = runBlocking {
        written(TunnelState.DISCONNECTING)
        ShadowSystemClock.advanceBy(Duration.ofMillis(WIDGET_STATE_GRACE_MILLIS + 1))

        assertEquals(TunnelState.DISCONNECTED, control.settledState())
    }

    @Test
    fun `a stop with no tunnel process writes the tunnel down`() = runBlocking {
        written(TunnelState.CONNECTED)

        assertEquals(RemoteOutcome.ALREADY_DOWN, control.disconnect())
        assertEquals(TunnelState.DISCONNECTED, TunnelStateFile.read().state)
    }

    @Test
    fun `a stop with no tunnel process is not brought back by a reboot`() = runBlocking {
        written(TunnelState.CONNECTED)
        TunnelStateFile.update { it.copy(upWanted = true) }

        assertEquals(RemoteOutcome.ALREADY_DOWN, control.disconnect())
        assertEquals(false, TunnelStateFile.read().upWanted)
    }

    @Test
    fun `a write its caller gave up on leaves the document it found`() = runBlocking {
        written(TunnelState.CONNECTED)

        launch {
            cancel()
            TunnelStateFile.update { it.copy(state = TunnelState.DISCONNECTED) }
        }.join()

        assertEquals(TunnelFamily.AWG, TunnelStateFile.read().family)
        assertTrue(RuntimeEnvironment.getApplication().dataStoreFile("vpnState").exists())
    }

    @Test
    fun `a start of a session that is up leaves it connected`() = runBlocking {
        awgProcessRuns()
        written(TunnelState.CONNECTED)

        assertEquals(RemoteOutcome.ALREADY_UP, control.connect())
        assertEquals(TunnelState.CONNECTED, TunnelStateFile.read().state)
    }

    @Test
    fun `a start asks for the owner's process once, and not at all for a session that is down`() = runBlocking {
        ShadowVpnService.setPrepareResult(Intent())
        var asked = 0
        val counting = object : ContextWrapper(RuntimeEnvironment.getApplication()) {
            override fun getSystemService(name: String): Any? {
                if (name == ACTIVITY_SERVICE) asked++
                return super.getSystemService(name)
            }
        }
        awgProcessRuns()
        written(TunnelState.CONNECTED)

        assertEquals(RemoteOutcome.ALREADY_UP, RemoteTunnelControl(counting).connect())
        assertEquals(1, asked)

        written(TunnelState.DISCONNECTED)
        assertEquals(RemoteOutcome.NO_CONSENT, RemoteTunnelControl(counting).connect())
        assertEquals(1, asked)
    }

    @Test
    fun `a fresh and an old connecting hold a start back only while their process runs`() = runBlocking {
        ShadowVpnService.setPrepareResult(Intent())
        written(TunnelState.CONNECTING)
        assertEquals(RemoteOutcome.NO_CONSENT, control.connect())

        awgProcessRuns()
        assertEquals(RemoteOutcome.ALREADY_UP, control.connect())

        ShadowSystemClock.advanceBy(Duration.ofMillis(WIDGET_STATE_GRACE_MILLIS + 1))
        assertEquals(RemoteOutcome.ALREADY_UP, control.connect())

        shadowOf(RuntimeEnvironment.getApplication().getSystemService(ActivityManager::class.java)).setProcesses(emptyList())
        assertEquals(RemoteOutcome.NO_CONSENT, control.connect())
    }

    @Test
    fun `a stop names the session it was pressed for`() = runBlocking {
        awgProcessRuns()
        written(TunnelState.CONNECTED, session = 42L)

        assertEquals(RemoteOutcome.STOPPING, control.disconnect())
        val stop = shadowOf(RuntimeEnvironment.getApplication()).nextStartedService
        assertEquals(TunnelActions.STOP, stop.action)
        assertEquals(42L, stop.getLongExtra(TunnelExtras.STOP_SESSION, 0L))
    }

    @Test
    fun `a stop pressed before the started process came up still reaches it`() = runBlocking {
        ShadowVpnService.setPrepareResult(null)
        written(TunnelState.DISCONNECTED)
        assertEquals(RemoteOutcome.STARTING, control.connect())

        assertEquals(RemoteOutcome.STOPPING, control.disconnect())
        val started = shadowOf(RuntimeEnvironment.getApplication())
        assertEquals(null, started.nextStartedService.action)
        val stop = started.nextStartedService
        assertEquals(TunnelFamily.AWG.owner.className, stop.component?.className)
        assertEquals(TunnelActions.STOP, stop.action)
        assertEquals(TunnelState.DISCONNECTING, TunnelStateFile.read().state)
    }

    @Test
    fun `a stop pressed before the started session wrote names no session before it`() = runBlocking {
        ShadowVpnService.setPrepareResult(null)
        awgProcessRuns()
        written(TunnelState.DISCONNECTED, session = 42L)
        assertEquals(RemoteOutcome.STARTING, control.connect())

        assertEquals(RemoteOutcome.STOPPING, control.disconnect())
        val started = shadowOf(RuntimeEnvironment.getApplication())
        started.nextStartedService
        assertEquals(0L, started.nextStartedService.getLongExtra(TunnelExtras.STOP_SESSION, -1L))
    }

    private val circle = MemoryRecord(
        """{"protocol":"awg","sessionServerId":"a","serverCircle":[
            {"config":{"protocol":"awg","sessionServerId":"a","description":"Amsterdam"}},
            {"config":{"protocol":"xray","sessionServerId":"b","description":"Berlin","sessionCountry":"de"}}]}"""
    )

    @Test
    fun `a stop pressed before the chosen server wrote reaches its engine, not the former one`() = runBlocking {
        ShadowVpnService.setPrepareResult(null)
        for ((former, chosen) in listOf(TunnelFamily.AWG to "b", TunnelFamily.XRAY to "a")) {
            val target = if (chosen == "b") TunnelFamily.XRAY else TunnelFamily.AWG
            processRuns(former.owner)
            written(TunnelState.DISCONNECTED, family = former, session = 42L)
            val control = RemoteTunnelControl(RuntimeEnvironment.getApplication(), circle)
            assertEquals(RemoteOutcome.STARTING, control.startServer(chosen))

            assertEquals(RemoteOutcome.STOPPING, control.disconnect())
            val started = shadowOf(RuntimeEnvironment.getApplication())
            assertEquals(target.owner.className, started.nextStartedService.component?.className)
            val stop = started.nextStartedService
            assertEquals(target.owner.className, stop.component?.className)
            assertEquals(TunnelActions.STOP, stop.action)
            assertEquals(0L, stop.getLongExtra(TunnelExtras.STOP_SESSION, -1L))
            assertNull(started.nextStartedService)
        }
    }

    @Test
    fun `a chosen server is shown as the one being raised`() = runBlocking {
        ShadowVpnService.setPrepareResult(null)
        written(TunnelState.DISCONNECTED)

        RemoteTunnelControl(RuntimeEnvironment.getApplication(), circle).startServer("b")

        val shown = TunnelStateFile.read()
        assertEquals(TunnelState.CONNECTING, shown.state)
        assertEquals("Berlin", shown.serverName)
        assertEquals(TunnelFamily.XRAY, shown.family)
        assertEquals("de", shown.country)
        assertEquals(listOf("b", "a"), shown.servers.map { it.id })
    }

    @Test
    fun `a chosen server is followed by the rest of its circle in order`() = runBlocking {
        ShadowVpnService.setPrepareResult(null)
        written(TunnelState.DISCONNECTED)
        val entries = listOf("b", "c", "d", "a").joinToString { """{"config":{"protocol":"awg","sessionServerId":"$it"}}""" }
        val record = MemoryRecord("""{"protocol":"awg","sessionServerId":"a","serverCircle":[$entries]}""")

        RemoteTunnelControl(RuntimeEnvironment.getApplication(), record).startServer("c")

        assertEquals(listOf("c", "d", "a", "b"), TunnelStateFile.read().servers.map { it.id })
    }

    @Test
    fun `a chosen server the system refused to start leaves the state of the former one`() = runBlocking {
        ShadowVpnService.setPrepareResult(null)
        written(TunnelState.DISCONNECTED, session = 42L)
        val before = TunnelStateFile.read()
        val refusing = object : ContextWrapper(RuntimeEnvironment.getApplication()) {
            override fun startForegroundService(service: Intent): ComponentName? = throw IllegalStateException("In the background")
        }

        assertEquals(RemoteOutcome.START_REFUSED, RemoteTunnelControl(refusing, circle).startServer("b"))

        assertEquals(before, TunnelStateFile.read().copy(writtenAt = before.writtenAt))
    }

    @Test
    fun `a start long gone without a process is not stopped`() = runBlocking {
        written(TunnelState.CONNECTING)
        ShadowSystemClock.advanceBy(Duration.ofMillis(WIDGET_STATE_GRACE_MILLIS + 1))

        assertEquals(RemoteOutcome.ALREADY_DOWN, control.disconnect())
        assertEquals(null, shadowOf(RuntimeEnvironment.getApplication()).nextStartedService)
    }

    @Test
    fun `a system IKEv2 session outlives the process that followed it`() = runBlocking {
        systemIkev2Session()

        assertEquals(TunnelState.CONNECTED, control.settledState())
        assertEquals(RemoteOutcome.ALREADY_UP, control.connect())
    }

    @Test
    fun `a stop of a system IKEv2 session with no process goes to its service`() = runBlocking {
        systemIkev2Session()

        assertEquals(RemoteOutcome.STOPPING, control.disconnect())
        val stop = shadowOf(RuntimeEnvironment.getApplication()).nextStartedService
        assertEquals(Ikev2Service::class.java.name, stop.component?.className)
        assertEquals(TunnelActions.STOP, stop.action)
        assertEquals(TunnelState.DISCONNECTING, TunnelStateFile.read().state)
    }

    @Test
    fun `a start with no server opens nothing and writes nothing`() = runBlocking {
        written(TunnelState.DISCONNECTED, serverName = null)

        assertEquals(RemoteOutcome.NO_CONFIG, control.connect())
        assertEquals(TunnelState.DISCONNECTED, TunnelStateFile.read().state)
    }

    @Test
    fun `a tunnel without the VPN permission is not raised`() = runBlocking {
        ShadowVpnService.setPrepareResult(Intent())
        written(TunnelState.DISCONNECTED)

        assertEquals(RemoteOutcome.NO_CONSENT, control.connect())
        assertEquals(TunnelState.DISCONNECTED, TunnelStateFile.read().state)
    }

    @Test
    fun `a proxy session is raised without the VPN permission it never uses`() = runBlocking {
        ShadowVpnService.setPrepareResult(Intent())
        written(TunnelState.DISCONNECTED, proxySession = true)

        assertEquals(RemoteOutcome.STARTING, control.connect())
    }

    /** A directory where the file should be: every read of it fails until it is gone. */
    private fun unreadableState(): File = RuntimeEnvironment.getApplication().dataStoreFile("vpnState").apply { mkdirs() }

    @Test
    fun `a stop with a state that cannot be read still reaches the running session`() = runBlocking {
        awgProcessRuns()
        unreadableState()

        assertEquals(RemoteOutcome.STOPPING, control.disconnect())
        val stop = shadowOf(RuntimeEnvironment.getApplication()).nextStartedService
        assertEquals(TunnelFamily.AWG.owner.className, stop.component?.className)
        assertEquals(TunnelActions.STOP, stop.action)
    }

    @OptIn(ExperimentalSerializationApi::class)
    @Test
    fun `a state read again after a failure names the session to stop`() = runBlocking {
        awgProcessRuns()
        val blocked = unreadableState()
        val stopping = async(Dispatchers.IO) { control.disconnect() }

        delay(50)
        val document = TunnelStateDocument(state = TunnelState.CONNECTED, serverName = "Test", family = TunnelFamily.AWG, session = 42L)
        val next = File(blocked.parentFile, "vpnState.next").apply { writeBytes(ProtoBuf.encodeToByteArray(TunnelStateDocument.serializer(), document)) }
        blocked.delete()
        assertTrue(next.renameTo(blocked))

        assertEquals(RemoteOutcome.STOPPING, withTimeout(5_000) { stopping.await() })
        val stop = shadowOf(RuntimeEnvironment.getApplication()).nextStartedService
        assertEquals(42L, stop.getLongExtra(TunnelExtras.STOP_SESSION, 0L))
    }

    @Test
    fun `a toggle goes by the state read again after a failure`() = runBlocking {
        awgProcessRuns()
        written(TunnelState.CONNECTED)
        var reads = 0
        val control = RemoteTunnelControl(RuntimeEnvironment.getApplication()) {
            if (++reads == 1) throw IOException("The file is busy")
            TunnelStateFile.readOrThrow()
        }

        assertEquals(TunnelState.CONNECTED, control.settledState())
        assertEquals(2, reads)
    }

    @Test
    fun `a state no try reads is neither up nor down`() = runBlocking {
        awgProcessRuns()
        unreadableState()

        assertNull(control.settledState())
        assertNull(shadowOf(RuntimeEnvironment.getApplication()).nextStartedService)
    }

    @Test
    fun `the last server is raised by its row without a circle, and one replaced since is not`() = runBlocking {
        ShadowVpnService.setPrepareResult(null)
        val config = """{"protocol":"awg","sessionServerId":"a","description":"Amsterdam","networkServers":[]}"""
        written(TunnelState.DISCONNECTED)
        val control = RemoteTunnelControl(RuntimeEnvironment.getApplication(), MemoryRecord(config))
        assertEquals(RemoteOutcome.NO_CONFIG, control.startServer("b"))
        assertNull(shadowOf(RuntimeEnvironment.getApplication()).nextStartedService)

        assertEquals(RemoteOutcome.STARTING, control.startServer("a"))

        val started = shadowOf(RuntimeEnvironment.getApplication()).nextStartedService
        assertTrue(started.getBooleanExtra(TunnelExtras.BY_HAND, false))
        assertEquals(startOrigin(JSONObject(config).toString()), started.getStringExtra(TunnelExtras.CONFIG_ORIGIN))
        assertEquals(listOf("a"), TunnelStateFile.read().servers.map { it.id })
    }
}
