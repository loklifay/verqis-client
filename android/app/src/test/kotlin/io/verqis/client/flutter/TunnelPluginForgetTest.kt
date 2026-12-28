package io.verqis.client.flutter

import android.app.ActivityManager
import android.app.ActivityManager.RunningAppProcessInfo
import io.verqis.client.WIDGET_STATE_GRACE_MILLIS
import io.verqis.client.protocol.TunnelState
import io.verqis.client.service.ChannelKeys
import io.verqis.client.service.MemoryRecord
import io.verqis.client.service.ServiceAction
import io.verqis.client.service.SessionWrite
import io.verqis.client.service.TunnelFamily
import io.verqis.client.service.TunnelStateDocument
import io.verqis.client.service.TunnelStateFile
import io.verqis.client.service.WidgetServer
import io.verqis.client.service.advance
import io.verqis.client.service.waitUntil
import kotlin.concurrent.thread
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf

@RunWith(RobolectricTestRunner::class)
internal class TunnelPluginForgetTest : TunnelPluginTest() {

    private fun session(state: TunnelState) =
        TunnelStateDocument(
            state = state,
            serverName = "Server",
            family = TunnelFamily.AWG,
            session = 42L,
            upWanted = true,
            serverId = "gone",
            servers = listOf(WidgetServer("gone", "Server"))
        )

    /** Off the main thread, which the reading coroutine needs. */
    private fun written(document: TunnelStateDocument) {
        val writing = thread { runBlocking { TunnelStateFile.write(document) } }
        waitUntil("the state written") { !writing.isAlive }
    }

    private fun read(): TunnelStateDocument {
        var found: TunnelStateDocument? = null
        val reading = thread { found = runBlocking { TunnelStateFile.read() } }
        waitUntil("the state read") { !reading.isAlive }
        return checkNotNull(found)
    }

    private var polls = 0
    private var passed = 0

    /** Counted on the main thread, in the same pass that sets the delay before the next poll. */
    private fun countPolls() {
        harness.plugin.readTunnelState = { TunnelStateFile.readOrThrow().also { polls++ } }
    }

    /** The state is read off the main thread: the clock moves only once the read before has come back. */
    private fun passPoll() {
        waitUntil("the poll") { polls > passed }
        passed = polls
        advance(FORGET_POLL_MILLIS)
    }

    private fun awgProcessRuns() {
        val process = RunningAppProcessInfo(TunnelFamily.AWG.owner.processName(harness.app), 4242, emptyArray()).apply {
            importance = RunningAppProcessInfo.IMPORTANCE_FOREGROUND_SERVICE
        }
        shadowOf(harness.app.getSystemService(ActivityManager::class.java)).setProcesses(listOf(process))
    }

    @Test
    fun `with no service running the config of a deleted server is forgotten`() {
        val record = MemoryRecord("""{"protocol":"awg","sessionServerId":"gone"}""")
        harness.plugin.configRecord = record
        harness.attach()
        written(session(TunnelState.DISCONNECTED))

        val forgetting = harness.call { forgetServers(listOf("gone")) }
        waitUntil("the deletion answered") { forgetting.done }

        assertNull(forgetting.errorCode)
        assertEquals("", record.text)
        val found = read()
        assertNull(found.serverName)
        assertNull(found.family)
        assertNull(found.serverId)
        assertTrue(found.servers.isEmpty())
        assertEquals(false, found.upWanted)
    }

    @Test
    fun `a session whose process died is forgotten as one that is down`() {
        val record = MemoryRecord("""{"protocol":"awg","sessionServerId":"gone"}""")
        harness.plugin.configRecord = record
        harness.attach()
        written(session(TunnelState.CONNECTED))
        advance(WIDGET_STATE_GRACE_MILLIS)

        val forgetting = harness.call { forgetServers(listOf("gone")) }
        waitUntil("the deletion answered") { forgetting.done }

        assertNull(forgetting.errorCode)
        assertEquals("", record.text)
        assertNull(read().serverName)
    }

    @Test
    fun `with no service running the streamer mode reaches the state and the last config`() {
        val record = MemoryRecord("""{"protocol":"awg","anonymousNotification":false}""")
        harness.plugin.configRecord = record
        harness.attach()
        written(session(TunnelState.DISCONNECTED))
        val found = read()

        val hiding = harness.call { hideServerName(true) }
        waitUntil("the name hidden") { hiding.done }

        assertNull(hiding.errorCode)
        assertEquals("""{"protocol":"awg","anonymousNotification":true}""", record.text)
        assertEquals(found.copy(anonymous = true), read())

        val showing = harness.call { hideServerName(false) }
        waitUntil("the name shown") { showing.done }

        assertEquals("""{"protocol":"awg","anonymousNotification":false}""", record.text)
        assertEquals(found, read())
    }

    @Test
    fun `a running service is told of the streamer mode and writes for itself`() {
        harness.attachedTo(harness.awg)
        written(session(TunnelState.CONNECTED))

        val hiding = harness.call { hideServerName(true) }
        waitUntil("the service told") { hiding.done }

        assertTrue(harness.awg.sent(ServiceAction.HIDE_SERVER_NAME).single().getBoolean(ChannelKeys.SERVER_NAME_HIDDEN))
        assertFalse(read().anonymous)
    }

    @Test
    fun `a session raised while a deleted server is forgotten keeps its state`() {
        val fresh = session(TunnelState.CONNECTED).copy(session = 43L, serverName = "New", serverId = "new")
        harness.plugin.configRecord = MemoryRecord("""{"protocol":"awg","sessionServerId":"gone"}""")
        harness.attach()
        written(session(TunnelState.DISCONNECTED))
        var reads = 0
        harness.plugin.readTunnelState = {
            if (++reads == 2) TunnelStateFile.write(fresh)
            TunnelStateFile.readOrThrow()
        }

        val forgetting = harness.call { forgetServers(listOf("gone")) }
        waitUntil("the deletion answered") { forgetting.done }

        assertNull(forgetting.errorCode)
        assertEquals("New", read().serverName)
        assertEquals(43L, read().session)
    }

    @Test
    fun `with no service running the config of another server stays`() {
        val config = """{"protocol":"awg","sessionServerId":"kept"}"""
        val record = MemoryRecord(config)
        harness.plugin.configRecord = record
        harness.attach()
        written(session(TunnelState.DISCONNECTED))

        val forgetting = harness.call { forgetServers(listOf("gone")) }
        waitUntil("the deletion answered") { forgetting.done }

        assertNull(forgetting.errorCode)
        assertEquals(config, record.text)
        assertEquals("Server", read().serverName)
    }

    @Test
    fun `a profile the system kept is named back while the rest is forgotten`() {
        harness.attach()
        harness.plugin.releaseProfile = { false }
        written(session(TunnelState.DISCONNECTED))

        val forgetting = harness.call { forgetSession() }
        waitUntil("the reset answered") { forgetting.done }

        assertEquals("tunnel_error", forgetting.errorCode)
        assertTrue(checkNotNull(forgetting.errorMessage).contains("IKEv2 profile"))
        assertFalse(checkNotNull(forgetting.errorMessage).contains("state file"))
        assertNull(read().serverName)
    }

    @Test
    fun `a session still stopping is forgotten once it is down, and stays forgotten on its way out`() {
        harness.attach()
        awgProcessRuns()
        written(session(TunnelState.DISCONNECTING))
        countPolls()

        val forgetting = harness.call { forgetSession() }
        repeat(5) { passPoll() }
        waitUntil("the read of the stopping state") { polls > passed }
        assertFalse(forgetting.done)
        assertEquals("Server", read().serverName)

        written(session(TunnelState.DISCONNECTED))
        passPoll()
        waitUntil("the session forgotten") { forgetting.done }

        forgetting.value
        assertNull(read().serverName)
        var last: SessionWrite? = null
        val leaving = thread { last = runBlocking { TunnelStateFile.writeSession(session(TunnelState.DISCONNECTED), claimed = true) } }
        waitUntil("the last write") { !leaving.isAlive }
        assertEquals(SessionWrite.WRITTEN, last)
        assertNull(read().serverName)
        assertNull(read().family)
    }

    @Test
    fun `a session that never comes down is named back`() {
        harness.attach()
        awgProcessRuns()
        written(session(TunnelState.CONNECTED))
        countPolls()

        val forgetting = harness.call { forgetSession() }
        repeat((FORGET_WAIT_MILLIS / FORGET_POLL_MILLIS).toInt()) {
            assertFalse(forgetting.done)
            passPoll()
        }
        waitUntil("the session named back") { forgetting.done }

        assertTrue(checkNotNull(forgetting.errorMessage).contains("state file"))
        assertEquals("Server", read().serverName)
    }
}
