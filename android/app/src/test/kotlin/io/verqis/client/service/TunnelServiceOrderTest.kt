package io.verqis.client.service

import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import io.verqis.client.AwgService
import io.verqis.client.protocol.TunnelState
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf

@RunWith(RobolectricTestRunner::class)
internal class TunnelServiceOrderTest : ServiceTest() {

    @Test
    fun `a start during a stop raises the tunnel after it`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        awg.stopGate.close()

        tunnel.disconnect()
        waitUntil("the engine stopping") { awg.stops.get() == 1 }
        tunnel.connect()
        awg.stopGate.open()
        tunnel.network(NETWORK_ONE)

        waitUntil("connected again") { tunnel.state == TunnelState.CONNECTED && awg.starts.get() == 2 }
        assertEquals(2, awg.starts.get())
        assertEquals(1, awg.stops.get())
    }

    @Test
    fun `a start and a stop the main thread took in one go are told as a session that went down`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        tunnel.disconnect()
        waitUntil("disconnected") { tunnel.lastStatus() == TunnelState.DISCONNECTED }
        val before = tunnel.statuses().size

        tunnel.queue(ServiceAction.CONNECT, Bundle().apply { putString(ChannelKeys.VPN_CONFIG, DEFAULT_CONFIG) })
        tunnel.queue(ServiceAction.DISCONNECT)
        Handler(Looper.getMainLooper()).post { holdMainUntil { awg.stops.get() == 2 && tunnel.state == TunnelState.DISCONNECTED } }
        waitUntil("the engine stopped") { awg.stops.get() == 2 && tunnel.state == TunnelState.DISCONNECTED }
        settle()

        assertEquals(
            listOf(TunnelState.DISCONNECTING, TunnelState.DISCONNECTED),
            tunnel.statuses().drop(before).map { TunnelState.of(it) }
        )
        assertEquals(2, tunnel.events(ServiceEvent.SESSION_CLOSED).size)
    }

    @Test
    fun `a start taken before the main thread saw the last session down closes that session first`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        awg.stopGate.close()
        tunnel.disconnect()
        waitUntil("the engine stopping") { awg.stopGate.entered.get() == 1 }

        tunnel.queue(ServiceAction.CONNECT, Bundle().apply { putString(ChannelKeys.VPN_CONFIG, DEFAULT_CONFIG) })
        awg.stopGate.open()
        // Both the state and the end of the job that set it, which the state alone does not tell.
        holdMainUntil { false }
        tunnel.network(NETWORK_ONE)
        waitUntil("connected again") { awg.starts.get() == 2 && tunnel.lastStatus() == TunnelState.CONNECTED }

        assertEquals(1, tunnel.events(ServiceEvent.SESSION_CLOSED).size)
        assertTrue(TunnelState.DISCONNECTED in tunnel.statuses().map { TunnelState.of(it) })
    }

    @Test
    fun `a stop after a deferred start leaves the tunnel down`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        awg.stopGate.close()

        tunnel.disconnect()
        waitUntil("the engine stopping") { awg.stops.get() == 1 }
        tunnel.connect()
        tunnel.disconnect()
        awg.stopGate.open()

        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
        settle()
        assertEquals(TunnelState.DISCONNECTED, tunnel.state)
        assertEquals(1, awg.starts.get())
    }

    @Test
    fun `a session that does not come up in time is raised from scratch`() {
        val tunnel = awgService()
        awg.announces = false
        tunnel.connect()
        tunnel.network(NETWORK_ONE)
        waitUntil("the first attempt") { awg.starts.get() == 1 }

        var steps = 0
        while (awg.stops.get() == 0 && steps++ < 40) {
            advance(15_000)
            settle(20)
        }
        assertEquals(1, awg.stops.get())
        tunnel.network(NETWORK_ONE)

        waitUntil("the second attempt") { awg.starts.get() == 2 }
    }

    @Test
    fun `a stop while the raise from scratch waits leaves the tunnel down`() {
        val tunnel = awgService()
        awg.announces = false
        tunnel.connect()
        tunnel.network(NETWORK_ONE)
        waitUntil("the first attempt") { awg.starts.get() == 1 }
        awg.stopGate.close()
        var steps = 0
        while (awg.stopGate.entered.get() == 0 && steps++ < 40) {
            advance(15_000)
            settle(20)
        }
        assertEquals(1, awg.stopGate.entered.get())

        tunnel.disconnect()
        awg.stopGate.open()

        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
        settle()
        assertEquals(TunnelState.DISCONNECTED, tunnel.state)
        assertEquals(1, awg.starts.get())
    }

    @Test
    fun `the main thread does not wait for the engine to stop`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        awg.stopGate.close()
        awg.commandGate.close()

        val started = System.nanoTime()
        tunnel.disconnect()
        val tookMillis = (System.nanoTime() - started) / 1_000_000

        assertTrue("the disconnect held the main thread for $tookMillis ms", tookMillis < 2_000)
        awg.stopGate.open()
        awg.commandGate.open()
        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
    }

    @Test
    fun `a stop the engine never returns from still ends the service`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        awg.stopGate.close()

        tunnel.disconnect()
        waitUntil("the engine stopping") { awg.stopGate.entered.get() == 1 }
        advance(14_000L)
        assertFalse(shadowOf(tunnel.service).isStoppedBySelf)
        advance(1_500L)
        assertTrue(shadowOf(tunnel.service).isStoppedBySelf)
        advance(5_500L)

        assertTrue(tunnel.killed)
        awg.stopGate.open()
    }

    @Test
    fun `a stop after a change of network waits for the raise under way`() {
        val tunnel = awgService()
        awg.announces = false
        awg.startGate.close()
        tunnel.connect()
        tunnel.network(NETWORK_ONE)
        waitUntil("the engine starting") { awg.startGate.entered.get() == 1 }

        tunnel.network(NETWORK_TWO, link = linkProperties(address = "10.0.0.5/24"))
        tunnel.disconnect()
        settle()
        assertEquals("not while the engine starts", 0, awg.stops.get())
        awg.startGate.open()

        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
        assertEquals(1, awg.stops.get())
    }

    @Test
    fun `a reconnect waits for the raise a measurement is queued behind`() {
        val tunnel = awgService()
        awg.restartFails = false
        awg.startGate.close()
        tunnel.connectAndWait()

        app.sendBroadcast(Intent(TunnelActions.RECONNECT).setPackage(app.packageName))
        settle()
        assertEquals("not while the engine starts", 0, awg.tunnelRestarts.get())
        awg.startGate.open()

        waitUntil("raised again") { awg.tunnelRestarts.get() == 1 && tunnel.state == TunnelState.CONNECTED }
    }

    private fun failedRaiseWithHungStop(): Harness<*> {
        val tunnel = awgService()
        awg.startFailure = io.verqis.client.protocol.RaiseException("refused")
        awg.stopGate.close()
        tunnel.connect()
        tunnel.network(NETWORK_ONE)
        waitUntil("the failed raise stopping its engine") { awg.stopGate.entered.get() == 1 && tunnel.state == TunnelState.DISCONNECTED }
        return tunnel
    }

    @Test
    fun `a start after a failed raise the engine never returns from does not wait for good`() {
        val tunnel = failedRaiseWithHungStop()

        tunnel.connect()
        advance(14_000L)
        assertFalse(shadowOf(tunnel.service).isStoppedBySelf)
        advance(1_500L)
        assertTrue(shadowOf(tunnel.service).isStoppedBySelf)
        advance(5_500L)

        assertTrue(tunnel.killed)
        awg.stopGate.open()
    }

    @Test
    fun `a start after the deadline of a stop that hangs is given a deadline of its own`() {
        val tunnel = failedRaiseWithHungStop()
        advance(16_000L)

        tunnel.connect()
        advance(6_000L)
        assertFalse(tunnel.killed)
        advance(15_000L)

        assertTrue(tunnel.killed)
        awg.stopGate.open()
    }

    @Test
    fun `the stop deadline of a session that came down leaves the next one alone`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        awg.stopGate.close()
        tunnel.disconnect()
        waitUntil("the engine stopping") { awg.stopGate.entered.get() == 1 }
        awg.stopGate.open()
        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }

        tunnel.connectAndWait()
        advance(20_000L)

        assertEquals(TunnelState.CONNECTED, tunnel.state)
        assertFalse(shadowOf(tunnel.service).isStoppedBySelf)
    }

    @Test
    fun `a change of hopping or cover held in the queue does not reach the session raised after it`() {
        val tunnel = awgService()
        tunnel.connectAndWait("""{"protocol":"awg","description":"A"}""")
        settle()
        val entered = awg.commandGate.entered.get()
        awg.commandGate.close()

        tunnel.send(ServiceAction.PORT_HOPPING, Bundle().apply { putIntArray(ChannelKeys.PORT_HOPPING, intArrayOf(1000, 2000, 5, 10, 1)) })
        waitUntil("the hopping held") { awg.commandGate.entered.get() == entered + 1 }
        tunnel.send(ServiceAction.TRAFFIC_COVER, Bundle().apply {
            putString(ChannelKeys.TRAFFIC_COVER_MODE, "steady")
            putIntArray(ChannelKeys.TRAFFIC_COVER, intArrayOf(64, 128, 100, 200, 1000))
        })
        tunnel.disconnect()
        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
        tunnel.connect("""{"protocol":"awg","description":"B"}""")
        tunnel.network(NETWORK_ONE)
        settle()
        awg.commandGate.open()

        waitUntil("connected to B") { tunnel.state == TunnelState.CONNECTED && "start B" in awg.calls }
        settle()
        val seen = awg.calls.filter { it.startsWith("start") || it.startsWith("setHopBand") || it.startsWith("setTrafficCover") }
        assertEquals(listOf("start A", "setHopBand(1000-2000)", "start B"), seen)
    }

    @Test
    fun `a failed re-raise stops the engine it leaves behind`() {
        val tunnel = awgService()
        awg.pathNarrower = 1280

        tunnel.connect()
        tunnel.network(NETWORK_ONE)

        waitUntil("the failed re-raise lowering the session") {
            awg.tunnelRestarts.get() == 1 && tunnel.state == TunnelState.DISCONNECTED && awg.stops.get() == 1
        }
        settle()
        assertEquals(1, awg.stops.get())
        assertEquals(TunnelState.DISCONNECTED, tunnel.state)
    }

    @Test
    fun `a failed raise sends the error before the disconnected status`() {
        val tunnel = awgService()
        awg.startFailure = io.verqis.client.protocol.RaiseException("refused")

        tunnel.connect()
        tunnel.network(NETWORK_ONE)
        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED && tunnel.errors().isNotEmpty() }
        settle()

        val order = tunnel.received.map { it.event to TunnelState.of(it.data) }
        val error = order.indexOfFirst { it.first == ServiceEvent.ERROR }
        val down = order.indexOfLast { it.first == ServiceEvent.STATUS_CHANGED && it.second == TunnelState.DISCONNECTED }
        assertEquals(listOf("tunnel_error"), tunnel.errors())
        assertTrue("the error came after the disconnected status: $order", error in 0 until down)
    }

    /** The teardown gives the engine five seconds of real time, the insurance runs on the clock of the test. */
    private fun destroyedOverHangingStop(): Harness<*> {
        val tunnel = awgHarness(bind = false, register = false)
        tunnel.service.onStartCommand(Intent(app, AwgService::class.java).putExtra(TunnelExtras.VPN_CONFIG, DEFAULT_CONFIG), 0, 1)
        tunnel.network(NETWORK_ONE)
        waitUntil("connected") { tunnel.state == TunnelState.CONNECTED }
        awg.stopGate.close()
        tunnel.service.onStartCommand(Intent(app, AwgService::class.java).setAction(TunnelActions.STOP), 0, 2)
        waitUntil("the engine stopping") { awg.stopGate.entered.get() == 1 }
        tunnel.destroy()
        settle(6_000)
        return tunnel
    }

    @Test
    fun `an engine that hangs past the end of its service ends the process`() {
        val tunnel = destroyedOverHangingStop()

        advance(10_000L)

        assertTrue(tunnel.killed)
        awg.stopGate.open()
    }

    @Test
    fun `an engine that hangs past the end of its service leaves a later one alive`() {
        val tunnel = destroyedOverHangingStop()
        awgService()

        advance(10_000L)

        assertFalse(tunnel.killed)
        awg.stopGate.open()
    }
}
