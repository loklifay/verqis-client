package io.verqis.client.service

import android.content.Intent
import io.verqis.client.AwgService
import io.verqis.client.protocol.TunnelState
import io.verqis.client.widgetSettledState
import java.io.File
import java.time.Duration
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.protobuf.ProtoBuf
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.shadows.ShadowSystemClock

@RunWith(RobolectricTestRunner::class)
internal class TunnelStateFileTest : ServiceTest() {

    @OptIn(ExperimentalSerializationApi::class)
    @Test
    fun `the document numbers its fields in order and its enums by ordinal`() {
        val document = TunnelStateDocument(
            state = TunnelState.CONNECTED,
            serverName = "S",
            family = TunnelFamily.XRAY,
            alwaysOn = true,
            lockdown = false,
            anonymous = true,
            proxy = true,
            writtenAt = 5L
        )

        val bytes = ProtoBuf.encodeToByteArray(TunnelStateDocument.serializer(), document)

        val expected = byteArrayOf(
            0x08, 0x01,
            0x12, 0x01, 'S'.code.toByte(),
            0x18, 0x03,
            0x20, 0x01,
            0x28, 0x00,
            0x30, 0x01,
            0x38, 0x01,
            0x40, 0x05
        )
        assertArrayEquals(expected, bytes)
    }

    @Test
    fun `a write stamps its moment and tells the widget`() {
        runBlocking { TunnelStateFile.write(TunnelStateDocument(state = TunnelState.CONNECTED, family = TunnelFamily.AWG)) }

        val written = runBlocking { TunnelStateFile.read() }
        assertEquals(TunnelState.CONNECTED, written.state)
        assertTrue(written.writtenAt > 0L)
        assertEquals(1, dependencies.stateWrites.get())
    }

    @Test
    fun `a replace lands on the document it read`() {
        runBlocking { TunnelStateFile.write(TunnelStateDocument(state = TunnelState.CONNECTED, family = TunnelFamily.AWG)) }
        val seen = runBlocking { TunnelStateFile.read() }

        val replaced = runBlocking { TunnelStateFile.replace(seen) { it.copy(state = TunnelState.DISCONNECTED) } }

        assertEquals(TunnelState.DISCONNECTED, replaced?.state)
        assertEquals(replaced, runBlocking { TunnelStateFile.read() })
        assertEquals(2, dependencies.stateWrites.get())
    }

    @Test
    fun `a replace leaves a document written after its read`() {
        runBlocking { TunnelStateFile.write(TunnelStateDocument(state = TunnelState.DISCONNECTED, family = TunnelFamily.AWG)) }
        val seen = runBlocking { TunnelStateFile.read() }
        runBlocking { TunnelStateFile.write(TunnelStateDocument(state = TunnelState.CONNECTED, family = TunnelFamily.XRAY)) }
        val fresh = runBlocking { TunnelStateFile.read() }

        val replaced = runBlocking { TunnelStateFile.replace(seen) { it.copy(state = TunnelState.DISCONNECTED) } }

        assertNull(replaced)
        assertEquals(fresh, runBlocking { TunnelStateFile.read() })
        assertEquals(2, dependencies.stateWrites.get())
    }

    @Test
    fun `a change that yields moves no time and tells nobody`() {
        runBlocking { TunnelStateFile.writeSession(session(2L, TunnelState.CONNECTED, TunnelFamily.XRAY), claimed = false) }
        val found = runBlocking { TunnelStateFile.read() }
        ShadowSystemClock.advanceBy(Duration.ofSeconds(1))

        val late = runBlocking { TunnelStateFile.writeSession(session(1L, TunnelState.CONNECTED, TunnelFamily.AWG), claimed = true) }
        val guessed = runBlocking { TunnelStateFile.replace(TunnelStateDocument()) { it.copy(anonymous = true) } }

        assertEquals(SessionWrite.TAKEN_OVER, late)
        assertNull(guessed)
        assertEquals(found, runBlocking { TunnelStateFile.read() })
        assertEquals(1, dependencies.stateWrites.get())

        assertTrue(runBlocking { TunnelStateFile.update { it } })
        assertEquals(found.writtenAt + 1_000L, runBlocking { TunnelStateFile.read() }.writtenAt)
        assertEquals(2, dependencies.stateWrites.get())
    }

    @Test
    fun `hiding the server name moves no time and tells the widget once`() {
        runBlocking { TunnelStateFile.write(TunnelStateDocument(state = TunnelState.CONNECTED, serverName = "Server")) }
        val found = runBlocking { TunnelStateFile.read() }
        ShadowSystemClock.advanceBy(Duration.ofSeconds(1))

        assertTrue(runBlocking { TunnelStateFile.hideServerName(true) })
        assertTrue(runBlocking { TunnelStateFile.hideServerName(true) })
        assertEquals(found.copy(anonymous = true), runBlocking { TunnelStateFile.read() })
        assertEquals(2, dependencies.stateWrites.get())

        assertTrue(runBlocking { TunnelStateFile.hideServerName(false) })
        assertEquals(found, runBlocking { TunnelStateFile.read() })
    }

    @Test
    fun `a write the disk refused is told to nobody`() {
        File(app.filesDir, "datastore/vpnState").mkdirs()

        assertFalse(runBlocking { TunnelStateFile.write(TunnelStateDocument(state = TunnelState.CONNECTED)) })
        assertEquals(
            SessionWrite.FAILED,
            runBlocking { TunnelStateFile.writeSession(session(1L, TunnelState.CONNECTED, TunnelFamily.AWG), claimed = true) }
        )
        assertNull(runBlocking { TunnelStateFile.replace(TunnelStateDocument()) { it.copy(anonymous = true) } })
        assertEquals(0, dependencies.stateWrites.get())
    }

    @Test
    fun `a write its caller gave up on leaves the document found`() {
        runBlocking { TunnelStateFile.write(TunnelStateDocument(state = TunnelState.CONNECTED, family = TunnelFamily.AWG)) }

        runBlocking {
            val writing = launch(Dispatchers.IO) {
                TunnelStateFile.update { found ->
                    coroutineContext.cancel(CancellationException("the caller left"))
                    found.copy(state = TunnelState.DISCONNECTED, family = null)
                }
            }
            withTimeout(5_000) { writing.join() }
        }

        val found = runBlocking { TunnelStateFile.read() }
        assertEquals(TunnelFamily.AWG, found.family)
        assertTrue(File(app.filesDir, "datastore/vpnState").exists())
    }

    @Test
    fun `a disconnect nobody finishes settles as disconnected`() {
        assertEquals(TunnelState.DISCONNECTED, widgetSettledState(TunnelState.DISCONNECTING, 15_001L, serviceAlive = false))
        assertEquals(TunnelState.DISCONNECTING, widgetSettledState(TunnelState.DISCONNECTING, 15_001L, serviceAlive = true))
    }

    @Test
    fun `the service writes every state of its session`() {
        val tunnel = awgService()

        tunnel.connectAndWait("""{"protocol":"awg","description":"Server"}""")

        waitUntil("the file") { runBlocking { TunnelStateFile.read() }.state == TunnelState.CONNECTED }
        val written = runBlocking { TunnelStateFile.read() }
        assertEquals("Server", written.serverName)
        assertEquals(TunnelFamily.AWG, written.family)
        assertEquals(false, written.alwaysOn)
        waitUntil("the outside told") { TunnelState.CONNECTED in dependencies.externalStates }
    }

    private fun session(id: Long, state: TunnelState, family: TunnelFamily) =
        TunnelStateDocument(state = state, family = family, session = id)

    @Test
    fun `a session that wrote the file leaves it to the one that took over`() {
        runBlocking { TunnelStateFile.writeSession(session(1L, TunnelState.CONNECTED, TunnelFamily.AWG), claimed = false) }
        runBlocking { TunnelStateFile.writeSession(session(2L, TunnelState.CONNECTED, TunnelFamily.XRAY), claimed = false) }

        val late = runBlocking {
            TunnelStateFile.writeSession(session(1L, TunnelState.RECONNECTING, TunnelFamily.AWG), claimed = true)
        }

        assertEquals(SessionWrite.TAKEN_OVER, late)
        val found = runBlocking { TunnelStateFile.read() }
        assertEquals(TunnelFamily.XRAY, found.family)
        assertEquals(TunnelState.CONNECTED, found.state)
        assertEquals(2, dependencies.stateWrites.get())
    }

    @Test
    fun `a session that ended leaves the file to a start of another engine not yet answered`() {
        runBlocking { TunnelStateFile.writeSession(session(1L, TunnelState.DISCONNECTED, TunnelFamily.AWG), claimed = false) }
        runBlocking { TunnelStateFile.write(session(0L, TunnelState.CONNECTING, TunnelFamily.XRAY)) }

        val late = runBlocking { TunnelStateFile.writeSession(session(1L, TunnelState.DISCONNECTED, TunnelFamily.AWG), claimed = true) }
        assertEquals(SessionWrite.TAKEN_OVER, late)
        assertEquals(TunnelFamily.XRAY, runBlocking { TunnelStateFile.read() }.family)

        val answered = runBlocking { TunnelStateFile.writeSession(session(2L, TunnelState.CONNECTING, TunnelFamily.XRAY), claimed = false) }
        assertEquals(SessionWrite.WRITTEN, answered)
    }

    @Test
    fun `a forgotten session's late write brings nothing of its server back`() {
        val ended = session(1L, TunnelState.DISCONNECTED, TunnelFamily.AWG).copy(
            serverName = "Gone",
            serverId = "gone",
            country = "nl",
            servers = listOf(WidgetServer("gone", "Gone"), WidgetServer("other", "Other")),
            anonymous = true
        )
        runBlocking { TunnelStateFile.writeSession(ended, claimed = false) }
        runBlocking { TunnelStateFile.update { it.forgotten() } }

        runBlocking { TunnelStateFile.writeSession(ended, claimed = true) }

        val found = runBlocking { TunnelStateFile.read() }
        assertEquals(TunnelStateDocument(session = 1L, anonymous = true, upWanted = false, writtenAt = found.writtenAt), found)
    }

    @Test
    fun `a write that holds no word on the wish keeps the one in the file`() {
        runBlocking { TunnelStateFile.writeSession(session(1L, TunnelState.CONNECTED, TunnelFamily.AWG).copy(upWanted = true), claimed = false) }

        runBlocking { TunnelStateFile.writeSession(session(1L, TunnelState.DISCONNECTED, TunnelFamily.AWG), claimed = true) }
        assertEquals(true, runBlocking { TunnelStateFile.read() }.upWanted)

        runBlocking {
            TunnelStateFile.writeSession(session(1L, TunnelState.DISCONNECTED, TunnelFamily.AWG).copy(upWanted = false), claimed = true)
        }
        assertEquals(false, runBlocking { TunnelStateFile.read() }.upWanted)
    }

    @Test
    fun `a session writes over one that ended`() {
        runBlocking { TunnelStateFile.writeSession(session(2L, TunnelState.DISCONNECTED, TunnelFamily.XRAY), claimed = false) }

        val written = runBlocking {
            TunnelStateFile.writeSession(session(1L, TunnelState.CONNECTED, TunnelFamily.AWG), claimed = true)
        }

        assertEquals(SessionWrite.WRITTEN, written)
        assertEquals(TunnelFamily.AWG, runBlocking { TunnelStateFile.read() }.family)
    }

    @Test
    fun `a write queued before a hand-over yields to the session that took over and ended`() {
        val tunnel = awgService()
        dependencies.externalGate.close()
        tunnel.connect()
        tunnel.network(NETWORK_ONE)
        waitUntil("connected") { tunnel.state == TunnelState.CONNECTED }
        waitUntil("the first write held") { dependencies.externalGate.entered.get() == 1 }
        val handed = runBlocking { TunnelStateFile.read() }.session
        tunnel.service.onStartCommand(
            Intent(app, AwgService::class.java).setAction(TunnelActions.HANDED_OVER).putExtra(TunnelExtras.HAND_OVER_SESSION, handed),
            0,
            2
        )
        idle()
        runBlocking {
            TunnelStateFile.writeSession(session(2L, TunnelState.CONNECTED, TunnelFamily.XRAY), claimed = false)
            TunnelStateFile.writeSession(session(2L, TunnelState.DISCONNECTED, TunnelFamily.XRAY), claimed = true)
        }

        dependencies.externalGate.open()
        settle()

        val found = runBlocking { TunnelStateFile.read() }
        assertEquals(2L, found.session)
        assertEquals(TunnelState.DISCONNECTED, found.state)
        assertEquals(listOf(TunnelState.CONNECTING), dependencies.externalStates.toList())
    }
}
