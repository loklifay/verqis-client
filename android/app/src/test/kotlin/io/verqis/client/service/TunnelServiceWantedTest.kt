package io.verqis.client.service

import android.content.Intent
import android.os.Bundle
import io.verqis.client.protocol.TunnelState
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.shadows.ShadowVpnService

private const val HOUR_MILLIS = 60 * 60 * 1000L

@RunWith(RobolectricTestRunner::class)
internal class TunnelServiceWantedTest : ServiceTest() {

    private fun written(): TunnelStateDocument = runBlocking { TunnelStateFile.read() }

    private fun Harness<*>.pause() =
        send(ServiceAction.PAUSE, Bundle().apply { putLong(ChannelKeys.PAUSED_UNTIL, System.currentTimeMillis() + HOUR_MILLIS) })

    /** Up in the file too, so a later wait for «disconnected» does not pass on the file's default. */
    private fun raisedSession(): Harness<*> {
        val tunnel = awgService()
        tunnel.connectAndWait()
        waitUntil("the session written") { written().state == TunnelState.CONNECTED }
        return tunnel
    }

    @Test
    fun `a raised session is wanted up`() {
        raisedSession()

        assertEquals(true, written().upWanted)
    }

    @Test
    fun `a paused session stays wanted up`() {
        val tunnel = raisedSession()

        tunnel.pause()

        waitUntil("the pause written") { written().state == TunnelState.DISCONNECTED }
        assertEquals(true, written().upWanted)
    }

    @Test
    fun `a stop by hand during a pause is no longer wanted up`() {
        val tunnel = raisedSession()
        tunnel.pause()
        waitUntil("the pause written") { written().state == TunnelState.DISCONNECTED }

        tunnel.disconnect()

        waitUntil("the stop written") { written().upWanted == false }
    }

    @Test
    fun `a stop by hand is no longer wanted up`() {
        val tunnel = raisedSession()

        tunnel.disconnect()

        waitUntil("the stop written") { written().state == TunnelState.DISCONNECTED }
        assertEquals(false, written().upWanted)
    }

    @Test
    fun `a switch to another server leaves the wish to the session it starts`() {
        val tunnel = raisedSession()

        tunnel.disconnect(switching = true)

        waitUntil("the switch written") { written().state == TunnelState.DISCONNECTED }
        assertEquals(true, written().upWanted)
    }

    private fun write(change: (TunnelStateDocument) -> TunnelStateDocument) = runBlocking { TunnelStateFile.update(change) }

    /** A session down, and over it in the file the guess of a widget that picked another server. */
    private fun guessedStart(): Pair<Harness<*>, TunnelStateDocument> {
        val tunnel = raisedSession()
        tunnel.disconnect()
        waitUntil("the stop written") { written().state == TunnelState.DISCONNECTED }
        settle()
        val last = written()
        write { it.copy(state = TunnelState.CONNECTING, session = 0L, serverName = "Guess", serverId = "guess") }
        return tunnel to last
    }

    @Test
    fun `a refused start writes the last session back over the guess of its sender`() {
        val (tunnel, last) = guessedStart()

        tunnel.connect("{not json")

        waitUntil("the refusal written") { written().state == TunnelState.DISCONNECTED }
        assertEquals(last, written().copy(writtenAt = last.writtenAt))
    }

    @Test
    fun `a start without the consent is written over the guess of its sender`() {
        val (tunnel, _) = guessedStart()
        ShadowVpnService.setPrepareResult(Intent())

        tunnel.connect()

        waitUntil("the refusal written") { written().state == TunnelState.DISCONNECTED }
    }

    @Test
    fun `a refused start leaves the file to a session another service holds up`() {
        val (tunnel, _) = guessedStart()
        write { it.copy(state = TunnelState.CONNECTED, session = 77L, family = TunnelFamily.XRAY) }
        val held = written()

        tunnel.connect("{not json")
        settle()

        assertEquals(held, written())
    }

    @Test
    fun `a revoke for another VPN is no longer wanted up`() {
        val tunnel = raisedSession()

        tunnel.service.onRevoke()
        idle()

        waitUntil("the revoke written") { written().state == TunnelState.DISCONNECTED }
        assertEquals(false, written().upWanted)
    }
}
