package io.verqis.client.service

import android.content.Intent
import android.net.ConnectivityManager
import android.net.ConnectivityManager.NetworkCallback
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import io.verqis.client.protocol.TunnelState
import io.verqis.client.protocol.TunnelStatistics
import io.verqis.client.util.DUAL_PATH_METERED_BUDGET
import io.verqis.client.util.NO_METERED_CEILING
import io.verqis.client.util.SecondChannelState
import java.util.concurrent.atomic.AtomicLong
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowLog
import org.robolectric.shadows.ShadowNetwork

private const val KIB = 1024L

@RunWith(RobolectricTestRunner::class)
internal class TunnelServiceHealthTest : ServiceTest() {

    private val manager: ConnectivityManager get() = app.getSystemService(ConnectivityManager::class.java)

    private fun secondChannelCallbacks(): List<NetworkCallback> =
        shadowOf(manager).networkCallbacks.filter { it.javaClass.name.contains("SecondChannel") }

    /** Bytes leave and nothing comes back, as from a server that forgot the session. */
    private fun FakeEngine.silentServer(handshake: Long = 10L) {
        val sent = AtomicLong()
        sampler = { TunnelStatistics(rxBytes = 1_000L, txBytes = sent.addAndGet(64 * KIB), lastHandshakeSeconds = handshake) }
    }

    @Test
    fun `a silent server walks the ladder and is then named unanswered`() {
        val tunnel = awgService()
        awg.restartFails = false
        tunnel.connectAndWait()
        awg.silentServer()

        stepUntil("a wake") { "wakeAfterSleep" in awg.calls }
        assertFalse("rebindSocket" in awg.calls)
        stepUntil("a new socket") { "rebindSocket" in awg.calls }
        assertEquals(0, awg.tunnelRestarts.get())
        stepUntil("a reconnect") { awg.tunnelRestarts.get() == 1 }
        waitUntil("connected again") { tunnel.lastStatus() == TunnelState.CONNECTED }
        assertFalse(tunnel.statuses().last().getBoolean(ChannelKeys.UNANSWERED))

        stepUntil("unanswered") { tunnel.statuses().last().getBoolean(ChannelKeys.UNANSWERED) }
        assertEquals(TunnelState.CONNECTED, TunnelState.of(tunnel.statuses().last()))

        tunnel.send(ServiceAction.RECONFIGURE, Bundle().apply {
            putInt(ChannelKeys.RECONFIGURE_REQUEST, 1)
            putString(ChannelKeys.RECONFIGURE_CONFIG, """{"protocol":"awg","description":"B","sessionServerId":"b","sessionConfigDigest":"2"}""")
        })
        waitUntil("another server taken") { tunnel.statuses().last().getString(ChannelKeys.SESSION_SERVER_ID) == "b" }
        assertFalse("a live change to another server forgets the silence", tunnel.statuses().last().getBoolean(ChannelKeys.UNANSWERED))
        assertEquals("2", tunnel.statuses().last().getString(ChannelKeys.CONFIG_DIGEST))
        waitUntil("the record") { JSONObject(dependencies.record.text).optString("sessionServerId") == "b" }
    }

    @Test
    fun `a selector's server that answers does not hide a silent one`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        val moved = AtomicLong()
        awg.sampler = {
            val bytes = moved.addAndGet(64 * KIB)
            TunnelStatistics(
                rxBytes = 1_000L + bytes,
                txBytes = 2 * bytes,
                lastHandshakeSeconds = 10L,
                selectorRxBytes = bytes,
                selectorTxBytes = bytes,
            )
        }

        stepUntil("a wake") { "wakeAfterSleep" in awg.calls }
    }

    @Test
    fun `a session back up before the main thread saw it reconnect is watched on`() {
        val tunnel = awgService()
        awg.restartFails = false
        tunnel.connectAndWait()
        settle()
        val before = tunnel.statuses().size

        app.sendBroadcast(Intent(TunnelActions.RECONNECT).setPackage(app.packageName))
        Handler(Looper.getMainLooper()).post { holdMainUntil { awg.tunnelRestarts.get() == 1 && tunnel.state == TunnelState.CONNECTED } }
        waitUntil("raised again") { awg.tunnelRestarts.get() == 1 && tunnel.state == TunnelState.CONNECTED }
        settle()

        assertEquals(
            listOf(TunnelState.RECONNECTING, TunnelState.CONNECTED),
            tunnel.statuses().drop(before).map { TunnelState.of(it) }
        )
        awg.silentServer()
        stepUntil("a wake") { "wakeAfterSleep" in awg.calls }
    }

    @Test
    fun `a session re-raised for its path before the main thread saw it is watched on`() {
        val tunnel = awgService()
        awg.restartFails = false
        awg.pathAnswers += 1400
        awg.measureGate.close()
        tunnel.connectAndWait()
        waitUntil("the path measuring") { awg.measureGate.entered.get() == 1 }
        settle()
        val before = tunnel.statuses().size

        awg.measureGate.open()
        // Until the measured size waits for the main thread, so the hold comes right behind it.
        holdMainUntil { false }
        Handler(Looper.getMainLooper()).post { holdMainUntil { awg.tunnelRestarts.get() == 1 && tunnel.state == TunnelState.CONNECTED } }
        waitUntil("raised again") { awg.tunnelRestarts.get() == 1 && tunnel.state == TunnelState.CONNECTED }
        settle()

        assertEquals(
            listOf(TunnelState.RECONNECTING, TunnelState.CONNECTED),
            tunnel.statuses().drop(before).map { TunnelState.of(it) }
        )
    }

    @Test
    fun `an engine nobody answers takes the ladder without a second channel`() {
        val tunnel = awgService()
        awg.room = true
        tunnel.connectAndWait()
        tunnel.send(ServiceAction.DUAL_PATH, Bundle().apply { putString(ChannelKeys.DUAL_PATH, "handover") })
        val delivered = AtomicLong()
        awg.sampler = {
            TunnelStatistics(
                rxBytes = 1_000L,
                txBytes = 5_000L,
                lastHandshakeSeconds = 10L,
                deliveredBytes = delivered.addAndGet(2 * KIB),
                answerWindowSeconds = 5
            )
        }

        stepUntil("a wake") { "wakeAfterSleep" in awg.calls }

        assertTrue(secondChannelCallbacks().isEmpty())
    }

    @Test
    fun `an XRay session in doubt is probed once`() {
        val tunnel = xrayService()
        xray.handshake = false
        xray.reached = false
        tunnel.connectAndWait("""{"protocol":"xray","description":"X"}""")
        xray.silentServer(handshake = 0L)

        stepUntil("a probe") { xray.probes.get() == 1 }
        stepUntil("a wake") { "wakeAfterSleep" in xray.calls }
        advance(5_000L)
        settle()

        assertEquals("no second probe while in doubt", 1, xray.probes.get())
    }

    @Test
    fun `an XRay session that answers the probe is not stepped`() {
        val tunnel = xrayService()
        xray.handshake = false
        xray.reached = true
        tunnel.connectAndWait("""{"protocol":"xray","description":"X"}""")
        xray.silentServer(handshake = 0L)

        stepUntil("a probe") { xray.probes.get() >= 2 }

        assertFalse("wakeAfterSleep" in xray.calls)
    }

    @Test
    fun `answers in scraps are published as they start and as a probe clears them`() {
        val tunnel = xrayService()
        xray.handshake = false
        xray.reached = false
        tunnel.connectAndWait("""{"protocol":"xray","description":"X"}""")
        val looks = AtomicLong()
        xray.sampler = {
            val look = looks.incrementAndGet()
            TunnelStatistics(rxBytes = 1_000L + look / 4, txBytes = look * KIB, lastHandshakeSeconds = 0L)
        }

        stepUntil("a probe") { xray.probes.get() == 1 }
        waitUntil("scraps published", 2_000L) { tunnel.statuses().last().getBoolean(ChannelKeys.STARVED) }
        xray.reached = true

        stepUntil("a second probe") { xray.probes.get() == 2 }
        waitUntil("scraps cleared", 2_000L) { !tunnel.statuses().last().getBoolean(ChannelKeys.STARVED) }
        assertEquals(TunnelState.CONNECTED, TunnelState.of(tunnel.statuses().last()))
        assertFalse(tunnel.statuses().last().getBoolean(ChannelKeys.UNANSWERED))
    }

    @Test
    fun `waking from deep sleep takes a step five seconds after the screen`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        val power = shadowOf(app.getSystemService(PowerManager::class.java))
        power.setIsDeviceIdleMode(true)
        app.sendBroadcast(Intent(PowerManager.ACTION_DEVICE_IDLE_MODE_CHANGED))
        idle()
        power.setIsDeviceIdleMode(false)
        awg.calls.clear()

        app.sendBroadcast(Intent(Intent.ACTION_SCREEN_ON))
        waitUntil("the tunnel woken") { awg.calls.count { it == "wakeAfterSleep" } == 1 }
        advance(5_000L)

        waitUntil("the step after waking") { awg.calls.count { it == "wakeAfterSleep" } == 2 }
    }

    @Test
    fun `the step after waking is not taken by a session raised before it was due`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        val power = shadowOf(app.getSystemService(PowerManager::class.java))
        power.setIsDeviceIdleMode(true)
        app.sendBroadcast(Intent(PowerManager.ACTION_DEVICE_IDLE_MODE_CHANGED))
        idle()
        power.setIsDeviceIdleMode(false)
        app.sendBroadcast(Intent(Intent.ACTION_SCREEN_ON))
        waitUntil("the tunnel woken") { awg.calls.count { it == "wakeAfterSleep" } == 1 }

        tunnel.disconnect()
        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
        tunnel.connectAndWait()
        awg.calls.clear()
        advance(5_000L)
        settle()

        assertFalse("wakeAfterSleep" in awg.calls)
    }

    @Test
    fun `a move in deep sleep takes its new socket once the idle ends, with the screen still off`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        val power = shadowOf(app.getSystemService(PowerManager::class.java))
        power.setIsDeviceIdleMode(true)
        app.sendBroadcast(Intent(PowerManager.ACTION_DEVICE_IDLE_MODE_CHANGED))
        idle()

        tunnel.network(NETWORK_TWO)
        settle()
        assertFalse("rebindSocket" in awg.calls)

        power.setIsDeviceIdleMode(false)
        app.sendBroadcast(Intent(PowerManager.ACTION_DEVICE_IDLE_MODE_CHANGED))

        waitUntil("the new socket") { awg.calls.count { it == "rebindSocket" } == 1 }
        app.sendBroadcast(Intent(Intent.ACTION_SCREEN_ON))
        settle()
        assertEquals("the debt is paid once", 1, awg.calls.count { it == "rebindSocket" })
    }

    @Test
    fun `the screen without deep sleep only wakes the tunnel`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        awg.calls.clear()

        app.sendBroadcast(Intent(Intent.ACTION_SCREEN_ON))
        waitUntil("the tunnel woken") { "wakeAfterSleep" in awg.calls }
        advance(5_000L)
        settle()

        assertEquals(1, awg.calls.count { it == "wakeAfterSleep" })
    }

    @Test
    fun `a session without room asks for no second channel`() {
        val tunnel = awgService()
        awg.room = false

        tunnel.connectAndWait("""{"protocol":"awg","description":"Test","dualPath":"always"}""")

        waitUntil("no room told") { awg.inputs.secondChannel == SecondChannelState.NO_ROOM }
        assertTrue(secondChannelCallbacks().isEmpty())
    }

    @Test
    fun `a spent budget lets the second channel go until a new session`() {
        val tunnel = awgService()
        awg.room = true
        tunnel.connectAndWait("""{"protocol":"awg","description":"Test","dualPath":"always"}""")
        waitUntil("a second channel asked for") { awg.inputs.secondChannel == SecondChannelState.WAITING }
        assertEquals(1, secondChannelCallbacks().size)

        awg.sample = TunnelStatistics(rxBytes = 1L, meteredSecondChannelBytes = 300 * KIB * KIB)
        stepUntil("the budget spent") { awg.inputs.secondChannel == SecondChannelState.BUDGET }
        assertTrue(secondChannelCallbacks().isEmpty())

        awg.sample = TunnelStatistics.EMPTY
        tunnel.disconnect()
        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
        tunnel.connectAndWait("""{"protocol":"awg","description":"Test","dualPath":"always"}""")
        waitUntil("asked for again") { awg.inputs.secondChannel == SecondChannelState.WAITING }
    }

    @Test
    fun `the engine stops at the budget and is let go of the ceiling once it is spent`() {
        val tunnel = awgService()
        awg.room = true
        tunnel.connectAndWait("""{"protocol":"awg","description":"Test","dualPath":"always"}""")
        waitUntil("the ceiling told") { awg.ceilings.lastOrNull() == DUAL_PATH_METERED_BUDGET }

        awg.sample = TunnelStatistics(rxBytes = 1L, meteredSecondChannelBytes = 300 * KIB * KIB)
        stepUntil("the budget spent") { awg.inputs.secondChannel == SecondChannelState.BUDGET }

        waitUntil("the ceiling lifted") { awg.ceilings.lastOrNull() == NO_METERED_CEILING }
    }

    @Test
    fun `the engine saying the budget is spent lets the second channel go before a count sees it`() {
        val tunnel = awgService()
        awg.room = true
        tunnel.connectAndWait("""{"protocol":"awg","description":"Test","dualPath":"always"}""")
        waitUntil("a second channel asked for") { awg.inputs.secondChannel == SecondChannelState.WAITING }

        awg.inputs.meteredBudgetSpent()

        waitUntil("the budget spent") { awg.inputs.secondChannel == SecondChannelState.BUDGET }
        assertTrue(secondChannelCallbacks().isEmpty())
        waitUntil("the ceiling lifted") { awg.ceilings.lastOrNull() == NO_METERED_CEILING }
    }

    @Test
    fun `only always has a ceiling`() {
        val tunnel = awgService()
        awg.room = true
        tunnel.connectAndWait("""{"protocol":"awg","description":"Test","dualPath":"always"}""")
        waitUntil("the ceiling told") { awg.ceilings.lastOrNull() == DUAL_PATH_METERED_BUDGET }

        tunnel.send(ServiceAction.DUAL_PATH, Bundle().apply { putString(ChannelKeys.DUAL_PATH, "handover") })

        waitUntil("the ceiling lifted") { awg.ceilings.lastOrNull() == NO_METERED_CEILING }
    }

    @Test
    fun `a failing link holds a second channel only while it fails`() {
        val tunnel = awgService()
        awg.room = true
        tunnel.connectAndWait(link = linkProperties(mtu = 1500))
        tunnel.send(ServiceAction.DUAL_PATH, Bundle().apply { putString(ChannelKeys.DUAL_PATH, "handover") })
        assertTrue(secondChannelCallbacks().isEmpty())

        tunnel.network(NETWORK_ONE, capabilities(validated = false), linkProperties(mtu = 1500))
        val request = secondChannelCallbacks().single()
        val cellular = ShadowNetwork.newInstance(10)
        request.onAvailable(cellular)
        request.onCapabilitiesChanged(cellular, capabilities(wifi = false, cellular = true, metered = true))
        request.onLinkPropertiesChanged(cellular, linkProperties(address = "100.64.0.2/32", mtu = 1500))
        request.onBlockedStatusChanged(cellular, false)
        val given = "setSecondChannel(${cellular.networkHandle},true)"
        waitUntil("the channel given") { given in awg.calls }

        awg.sample = TunnelStatistics(
            rxBytes = 1L,
            secondChannel = SecondChannelState.USING.wire,
            secondChannelLink = cellular.networkHandle
        )
        stepUntil("both networks named") { awg.inputs.namedNetworks()?.toList() == listOf(NETWORK_ONE, cellular) }

        awg.calls.clear()
        tunnel.network(NETWORK_ONE, capabilities(), linkProperties(mtu = 1500))
        advance(19_000L)
        settle()
        assertFalse("setSecondChannel(0,false)" in awg.calls)
        advance(1_500L)
        waitUntil("the channel let go") { "setSecondChannel(0,false)" in awg.calls && secondChannelCallbacks().isEmpty() }
        assertNull(awg.inputs.namedNetworks())
    }

    @Test
    fun `networks the system does not take are a warning only for a session with an interface`() {
        fun warned() = ShadowLog.getLogsForTag("TunnelService").any { "did not take the networks" in it.msg }
        val tunnel = awgService()
        tunnel.send(ServiceAction.DUAL_PATH, Bundle().apply { putString(ChannelKeys.DUAL_PATH, "handover") })
        tunnel.connectAndWait("""{"protocol":"awg","description":"Test","proxy":{"mode":"loopback","port":2080,"user":"u","password":"p"}}""")
        assertFalse(warned())
        tunnel.disconnect()
        waitUntil("down") { tunnel.lastStatus() == TunnelState.DISCONNECTED }

        tunnel.connectAndWait()
        waitUntil("the warning") { warned() }
    }

    @Test
    fun `a second link narrower than the session is not given to it`() {
        val tunnel = awgService()
        awg.room = true
        tunnel.connectAndWait(link = linkProperties(mtu = 1400))
        tunnel.send(ServiceAction.DUAL_PATH, Bundle().apply { putString(ChannelKeys.DUAL_PATH, "handover") })

        tunnel.network(NETWORK_ONE, capabilities(validated = false), linkProperties(mtu = 1400))
        val request = secondChannelCallbacks().single()
        val cellular = ShadowNetwork.newInstance(11)
        request.onAvailable(cellular)
        request.onCapabilitiesChanged(cellular, capabilities(wifi = false, cellular = true, metered = true))
        request.onLinkPropertiesChanged(cellular, linkProperties(address = "100.64.0.2/32", mtu = 1300))
        request.onBlockedStatusChanged(cellular, false)

        waitUntil("too small told") { awg.inputs.secondChannel == SecondChannelState.TOO_SMALL }
        assertFalse(awg.calls.any { it.startsWith("setSecondChannel(${cellular.networkHandle}") })
    }

    @Test
    fun `a second link that replaces the one given lets it go even when it does not fit`() {
        val tunnel = awgService()
        awg.room = true
        tunnel.connectAndWait(link = linkProperties(mtu = 1400))
        tunnel.send(ServiceAction.DUAL_PATH, Bundle().apply { putString(ChannelKeys.DUAL_PATH, "handover") })
        tunnel.network(NETWORK_ONE, capabilities(validated = false), linkProperties(mtu = 1400))
        val request = secondChannelCallbacks().single()
        val first = ShadowNetwork.newInstance(12)
        request.onAvailable(first)
        request.onCapabilitiesChanged(first, capabilities(wifi = false, cellular = true, metered = true))
        request.onLinkPropertiesChanged(first, linkProperties(address = "100.64.0.2/32", mtu = 1400))
        request.onBlockedStatusChanged(first, false)
        waitUntil("the channel given") { "setSecondChannel(${first.networkHandle},true)" in awg.calls }

        val second = ShadowNetwork.newInstance(13)
        request.onAvailable(second)
        request.onCapabilitiesChanged(second, capabilities(wifi = false, cellular = true, metered = true))
        request.onLinkPropertiesChanged(second, linkProperties(address = "100.64.0.3/32", mtu = 1300))
        request.onBlockedStatusChanged(second, false)

        waitUntil("too small told") { awg.inputs.secondChannel == SecondChannelState.TOO_SMALL }
        waitUntil("the first let go") { "setSecondChannel(0,false)" in awg.calls }
    }

    @Test
    fun `a live change of server judges a link without the old server's family again`() {
        val tunnel = awgService()
        awg.room = true
        tunnel.connectAndWait("""{"protocol":"awg","description":"A","sessionServerId":"a","dualPath":"always"}""")
        waitUntil("a second channel asked for") { awg.inputs.secondChannel == SecondChannelState.WAITING }
        val request = secondChannelCallbacks().single()
        val cellular = ShadowNetwork.newInstance(14)
        request.onAvailable(cellular)
        request.onCapabilitiesChanged(cellular, capabilities(wifi = false, cellular = true, metered = true))
        request.onLinkPropertiesChanged(cellular, linkProperties(address = "2001:db8::10/64", resolvers = emptyList(), gateway = "fe80::1"))
        request.onBlockedStatusChanged(cellular, false)
        val given = "setSecondChannel(${cellular.networkHandle},true)"
        waitUntil("the channel given") { given in awg.calls }

        awg.sample = TunnelStatistics(
            rxBytes = 1L,
            secondChannel = SecondChannelState.NO_PATH_IPV4.wire,
            secondChannelLink = cellular.networkHandle
        )
        stepUntil("no path to IPv4") { awg.inputs.secondChannel == SecondChannelState.NO_PATH_IPV4 }
        awg.sample = TunnelStatistics(rxBytes = 1L)

        tunnel.send(ServiceAction.RECONFIGURE, Bundle().apply {
            putInt(ChannelKeys.RECONFIGURE_REQUEST, 1)
            putString(ChannelKeys.RECONFIGURE_CONFIG, """{"protocol":"awg","description":"B","sessionServerId":"b","dualPath":"always"}""")
        })

        waitUntil("the channel given again") { awg.calls.count { it == given } == 2 }
        waitUntil("offered again") { awg.inputs.secondChannel == SecondChannelState.OFFERED }
    }
}
