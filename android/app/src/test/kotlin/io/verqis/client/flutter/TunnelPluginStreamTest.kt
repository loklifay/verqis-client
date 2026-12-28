package io.verqis.client.flutter

import android.content.Intent
import android.net.LinkProperties
import android.os.Bundle
import android.os.Messenger
import android.os.SystemClock
import io.verqis.client.flutter.pigeon.PortHoppingCall
import io.verqis.client.flutter.pigeon.TrafficCoverCall
import io.verqis.client.protocol.TunnelState
import io.verqis.client.protocol.TunnelStatistics
import io.verqis.client.service.ChannelKeys
import io.verqis.client.service.ServiceAction
import io.verqis.client.service.ServiceEvent
import io.verqis.client.service.ServiceOwner
import io.verqis.client.service.advance
import io.verqis.client.service.idle
import io.verqis.client.util.Failures
import io.verqis.client.util.Unexpected
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowNetwork

@RunWith(RobolectricTestRunner::class)
internal class TunnelPluginStreamTest : TunnelPluginTest() {

    private fun activeNetwork(validated: Boolean) {
        val connectivity = harness.app.connectivity()
        val active = checkNotNull(connectivity.activeNetwork)
        shadowOf(connectivity).setNetworkCapabilities(active, capabilities(validated = validated))
    }

    /** What the system tells the watcher of the networks under the tunnel. */
    private fun underlying(validated: Boolean, portal: Boolean = false) {
        val connectivity = harness.app.connectivity()
        val network = ShadowNetwork.newInstance(41)
        shadowOf(connectivity).networkCallbacks.toList().forEach {
            it.onCapabilitiesChanged(network, capabilities(validated = validated, portal = portal))
            // From Android 10 a network counts only once the system says whether the app may use it.
            it.onBlockedStatusChanged(network, false)
        }
        idle()
    }

    @Test
    fun `the first snapshot comes before any service`() {
        activeNetwork(validated = true)
        harness.attach()

        harness.listen()

        val first = harness.statuses().single()
        assertEquals(
            linkedMapOf(
                "state" to "unknown",
                "connectedForMillis" to 0L,
                "pauseLeftMillis" to 0L,
                "downByRule" to false,
                "downForPortal" to false,
                "stopAsked" to false,
                "unanswered" to false,
                "starved" to false,
                "localNetworksBehind" to false,
                "appsBehind" to false,
                "network" to "validated"
            ),
            first
        )
        assertTrue(harness.starts.isEmpty())
    }

    @Test
    fun `opening the app binds to every service without creating one`() {
        harness.attach()

        assertEquals(ServiceOwner.entries.toSet(), harness.system.owners())
        ServiceOwner.entries.forEach { assertEquals(0, harness.system.flagsOf(it)) }

        harness.plugin.requestStatus()
        assertEquals("binding again adds nothing", ServiceOwner.entries.size, harness.system.history.size)
    }

    @Test
    fun `a running service is attached alone and asked for its status`() {
        harness.system.running[ServiceOwner.XRAY] = harness.xray
        harness.attach()
        harness.listen()

        assertEquals(setOf(ServiceOwner.XRAY), harness.system.owners())
        assertEquals(
            listOf(ServiceAction.REGISTER_CLIENT, ServiceAction.SEND_STATISTICS, ServiceAction.REQUEST_STATUS),
            harness.xray.actions().take(3)
        )
        assertEquals(ChannelKeys.SCREEN_CLIENT, harness.xray.received[0].data.getString(ChannelKeys.CLIENT_NAME))
        assertFalse(harness.xray.received[1].data.getBoolean(ChannelKeys.SEND_STATISTICS))

        harness.xray.reply(ServiceEvent.STATUS, TunnelState.CONNECTED.status(5_000))

        assertEquals("connected", harness.lastStatus()["state"])
        assertEquals(5_000L, harness.lastStatus()["connectedForMillis"])
    }

    @Test
    fun `a service started later finds the channel itself`() {
        harness.attach()
        harness.listen()

        harness.system.run(harness.awg)
        harness.awg.reply(ServiceEvent.STATUS, TunnelState.CONNECTING.status())

        assertEquals(ServiceAction.REGISTER_CLIENT, harness.awg.actions().first())
        assertEquals("connecting", harness.lastStatus()["state"])
    }

    @Test
    fun `a process dying under a live tunnel is named before its disconnect`() {
        harness.attachedTo(harness.awg)
        harness.listen()
        harness.awg.reply(ServiceEvent.STATUS, TunnelState.CONNECTED.status(1_000))

        harness.system.kill(ServiceOwner.AWG)

        assertFalse(ServiceAction.UNREGISTER_CLIENT in harness.awg.actions())
        val last = harness.events().takeLast(2)
        assertEquals("engine_stopped", (last[0] as StreamEvent.Failure).code)
        val disconnected = (last[1] as StreamEvent.Value).value as Map<*, *>
        assertEquals("disconnected", disconnected["state"])
        assertEquals(0L, disconnected["connectedForMillis"])
        assertFalse(disconnected.containsKey("session"))
        assertEquals(ServiceOwner.entries.toSet(), harness.system.owners())
        ServiceOwner.entries.forEach { assertEquals(0, harness.system.flagsOf(it)) }
    }

    @Test
    fun `a service that ended on its own is quiet`() {
        harness.attachedTo(harness.awg)
        harness.listen()
        harness.awg.reply(ServiceEvent.STATUS, TunnelState.DISCONNECTED.status())
        val before = harness.events().size

        harness.system.kill(ServiceOwner.AWG)

        assertEquals(before, harness.events().size)
    }

    @Test
    fun `a dead target found by a send is named and rebound`() {
        harness.attachedTo(harness.awg)
        harness.listen()
        harness.awg.reply(ServiceEvent.STATUS, TunnelState.CONNECTING.status())
        harness.system.running.clear()

        harness.awg.dieUnderSenders()
        harness.plugin.setDualPath("always")
        idle()

        val last = harness.events().takeLast(2)
        assertEquals("engine_stopped", (last[0] as StreamEvent.Failure).code)
        assertEquals("disconnected", ((last[1] as StreamEvent.Value).value as Map<*, *>)["state"])
        assertEquals(ServiceOwner.entries.toSet(), harness.system.owners())
        ServiceOwner.entries.forEach { assertEquals(0, harness.system.flagsOf(it)) }
    }

    @Test
    fun `an error without a code is a tunnel error`() {
        harness.attachedTo(harness.awg)
        harness.listen()

        harness.awg.error(null, "Something broke")

        assertEquals(StreamEvent.Failure("tunnel_error", "Something broke"), harness.events().last())
    }

    @Test
    fun `an error comes before the disconnect it explains`() {
        harness.attachedTo(harness.awg)
        harness.listen()

        harness.awg.error("handshake_timeout")
        harness.awg.reply(ServiceEvent.STATUS_CHANGED, TunnelState.DISCONNECTED.status())

        val last = harness.events().takeLast(2)
        assertEquals("handshake_timeout", (last[0] as StreamEvent.Failure).code)
        assertEquals("disconnected", ((last[1] as StreamEvent.Value).value as Map<*, *>)["state"])
    }

    @Test
    fun `a change of the network under the tunnel republishes the session with its clock carried`() {
        harness.attachedTo(harness.awg)
        harness.listen()
        underlying(validated = true)
        harness.awg.reply(ServiceEvent.STATUS, TunnelState.CONNECTED.status(1_000))
        assertEquals("validated", harness.lastStatus()["network"])

        advance(10_000)
        underlying(validated = false, portal = true)

        val last = harness.lastStatus()
        assertEquals("portal", last["network"])
        assertEquals("connected", last["state"])
        assertEquals(11_000L, last["connectedForMillis"])
    }

    @Test
    fun `a status request without a service still publishes the snapshot`() {
        harness.attach()
        harness.listen()
        val before = harness.statuses().size

        harness.plugin.requestStatus()

        assertEquals(before + 1, harness.statuses().size)
    }

    @Test
    fun `the statistics subscription is the signal to send them`() {
        harness.attachedTo(harness.awg)
        val sample = Bundle().apply { putLong("rxBytes", 10L) }

        harness.messenger.listen(STATISTICS_CHANNEL)
        harness.awg.reply(ServiceEvent.STATISTICS, sample)
        harness.messenger.cancel(STATISTICS_CHANNEL)

        val wanted = harness.awg.sent(ServiceAction.SEND_STATISTICS).map { it.getBoolean(ChannelKeys.SEND_STATISTICS) }
        assertEquals(listOf(false, true, false), wanted)
        val sent = harness.messenger.events(STATISTICS_CHANNEL).single() as StreamEvent.Value
        assertEquals(TunnelStatistics.of(sample).toMap(), sent.value)
    }

    private fun statisticsWishes() =
        harness.awg.sent(ServiceAction.SEND_STATISTICS).map { it.getBoolean(ChannelKeys.SEND_STATISTICS) }

    @Test
    fun `a statistics wish the service did not take is told again`() {
        harness.attachedTo(harness.awg)
        harness.awg.clear()

        harness.awg.refuseNext(1)
        harness.messenger.listen(STATISTICS_CHANNEL)
        assertTrue(statisticsWishes().isEmpty())
        advance(STATISTICS_RETRY_MILLIS)
        assertEquals(listOf(true), statisticsWishes())

        harness.awg.refuseNext(2)
        harness.messenger.cancel(STATISTICS_CHANNEL)
        advance(STATISTICS_RETRY_MILLIS * 2)
        assertEquals(listOf(true, false), statisticsWishes())

        advance(STATISTICS_RETRY_MILLIS * 3)
        assertEquals("a wish taken is not told again", 2, statisticsWishes().size)
    }

    @Test
    fun `a statistics wish changed before it is told again is told as it is by then`() {
        harness.attachedTo(harness.awg)
        harness.awg.clear()

        harness.awg.refuseNext(1)
        harness.messenger.listen(STATISTICS_CHANNEL)
        harness.messenger.cancel(STATISTICS_CHANNEL)
        advance(STATISTICS_RETRY_MILLIS * 2)

        assertEquals(listOf(false), statisticsWishes())
    }

    @Test
    fun `a statistics wish not taken ends with its attachment`() {
        harness.attachedTo(harness.awg)
        harness.awg.clear()
        harness.awg.refuseNext(1)
        harness.messenger.listen(STATISTICS_CHANNEL)

        harness.detach()
        advance(STATISTICS_RETRY_MILLIS * 2)

        assertTrue(statisticsWishes().isEmpty())
    }

    @Test
    fun `a stop without a service publishes the disconnect itself`() {
        harness.attachedTo(harness.awg)
        harness.listen()
        harness.awg.reply(ServiceEvent.STATUS, TunnelState.CONNECTED.status(1_000))
        harness.system.running.clear()
        harness.system.bindingDied(ServiceOwner.AWG)
        assertEquals("connected", harness.lastStatus()["state"])

        harness.plugin.stop(false)

        val last = harness.lastStatus()
        assertEquals("disconnected", last["state"])
        assertEquals(0L, last["connectedForMillis"])
    }

    @Test
    fun `a pause is checked before it is sent`() {
        harness.attach()
        assertEquals("invalid_config", runCatchingCode { harness.plugin.pause(999_999) })
        assertEquals("service_unavailable", runCatchingCode { harness.plugin.pause(2_000_000) })

        harness.system.run(harness.awg)
        harness.awg.reply(ServiceEvent.STATUS, TunnelState.CONNECTED.status { putBoolean(ChannelKeys.ALWAYS_ON, true) })
        assertEquals("pause_unavailable", runCatchingCode { harness.plugin.pause(2_000_000) })

        harness.awg.reply(ServiceEvent.STATUS, TunnelState.CONNECTED.status())
        harness.plugin.pause(2_000_000)
        idle()
        assertEquals(2_000_000L, harness.awg.sent(ServiceAction.PAUSE).single().getLong(ChannelKeys.PAUSED_UNTIL))
    }

    @Test
    fun `a pause or a return the attached service did not take fails`() {
        harness.attachedTo(harness.awg)
        harness.awg.reply(ServiceEvent.STATUS, TunnelState.CONNECTED.status())
        harness.awg.refuseParcelsOver(0)

        assertEquals("service_unavailable", runCatchingCode { harness.plugin.pause(2_000_000) })
        assertEquals("service_unavailable", runCatchingCode { harness.plugin.resumeNow() })
    }

    @Test
    fun `a registration the service did not take is made again and the state asked anew`() {
        harness.awg.refuseNext(1)
        harness.attachedTo(harness.awg)
        assertEquals(listOf(ServiceAction.SEND_STATISTICS, ServiceAction.REQUEST_STATUS), harness.awg.actions())
        harness.listen()

        advance(REGISTER_RETRY_MILLIS)

        assertEquals(listOf(ServiceAction.REGISTER_CLIENT, ServiceAction.REQUEST_STATUS), harness.awg.actions().takeLast(2))
        harness.awg.status(TunnelState.CONNECTED)
        assertEquals("connected", harness.lastStatus()["state"])
    }

    @Test
    fun `a registration never taken binds the service again`() {
        harness.awg.refuseParcelsOver(0)
        harness.attachedTo(harness.awg)
        val bound = harness.system.history.count { it.owner == ServiceOwner.AWG }

        advance(REGISTER_RETRY_MILLIS * (REGISTER_ATTEMPTS - 1))

        assertEquals(bound + 1, harness.system.history.count { it.owner == ServiceOwner.AWG })
    }

    @Test
    fun `hopping and cover reach the session packed`() {
        harness.attachedTo(harness.awg)

        harness.plugin.setPortHopping(PortHoppingCall(51820, 51830, 30, 90, 10))
        harness.plugin.setPortHopping(null)
        harness.plugin.setTrafficCover(TrafficCoverCall("echo", 64, 512, 1000, 5000, 3000, listOf("10.8.1.1", "10.8.0.1")))
        harness.plugin.setTrafficCover(null)
        idle()

        val hops = harness.awg.sent(ServiceAction.PORT_HOPPING).map { it.getIntArray(ChannelKeys.PORT_HOPPING) }
        assertArrayEquals(intArrayOf(51820, 51830, 30, 90, 10), hops[0])
        assertArrayEquals(intArrayOf(0, 0, 0, 0, 0), hops[1])
        val covers = harness.awg.sent(ServiceAction.TRAFFIC_COVER)
        assertEquals("echo", covers[0].getString(ChannelKeys.TRAFFIC_COVER_MODE))
        assertArrayEquals(intArrayOf(64, 512, 1000, 5000, 3000), covers[0].getIntArray(ChannelKeys.TRAFFIC_COVER))
        assertEquals("10.8.1.1,10.8.0.1", covers[0].getString(ChannelKeys.TRAFFIC_COVER_TARGETS))
        assertEquals("", covers[1].getString(ChannelKeys.TRAFFIC_COVER_MODE))
        assertArrayEquals(intArrayOf(0, 0, 0, 0, 0), covers[1].getIntArray(ChannelKeys.TRAFFIC_COVER))
        assertEquals("", covers[1].getString(ChannelKeys.TRAFFIC_COVER_TARGETS))
    }

    @Test
    fun `live commands without a service go nowhere and are not kept`() {
        harness.attach()

        val servers = harness.call { setNetworkServers("[]") }
        harness.plugin.setDualPath("always")
        harness.plugin.forgetAutoBypassName("example.com")
        harness.system.run(harness.awg)

        assertEquals(
            listOf(ServiceAction.REGISTER_CLIENT, ServiceAction.SEND_STATISTICS, ServiceAction.REQUEST_STATUS),
            harness.awg.actions()
        )
        assertFalse(servers.value)
    }

    @Test
    fun `forgetting the automatic bypass names one entry or none`() {
        harness.attachedTo(harness.awg)

        harness.plugin.forgetAutoBypass()
        harness.plugin.forgetAutoBypassName("example.com")
        idle()

        val forgets = harness.awg.sent(ServiceAction.FORGET_AUTO_BYPASS)
        assertFalse(forgets[0].containsKey(ChannelKeys.AUTO_BYPASS_NAME))
        assertEquals("example.com", forgets[1].getString(ChannelKeys.AUTO_BYPASS_NAME))
    }

    @Test
    fun `a dead binding is recorded and bound again`() {
        harness.attachedTo(harness.awg)
        val before = Failures.kept().count { it.kind == Unexpected.BINDING_DIED.kind }
        harness.system.running.clear()

        harness.system.bindingDied(ServiceOwner.AWG)

        assertEquals(before + 1, Failures.kept().count { it.kind == Unexpected.BINDING_DIED.kind })
        assertEquals(ServiceOwner.entries.toSet(), harness.system.owners())
    }

    @Test
    fun `a refused binding is recorded and not kept`() {
        harness.system.refused += ServiceOwner.IKEV2
        val before = Failures.kept().count { it.kind == Unexpected.BIND_REFUSED.kind }

        harness.attach()

        assertEquals(before + 1, Failures.kept().count { it.kind == Unexpected.BIND_REFUSED.kind })
        assertEquals(setOf(ServiceOwner.AWG, ServiceOwner.XRAY), harness.system.owners())
    }

    @Test
    fun `detaching unregisters from the service and drops every binding`() {
        harness.attachedTo(harness.awg)
        val client: Messenger = harness.awg.client

        harness.detach()

        val unregister = harness.awg.received.last()
        assertEquals(ServiceAction.UNREGISTER_CLIENT, unregister.action)
        assertEquals(client, unregister.replyTo)
        assertTrue(harness.system.bound.isEmpty())
        assertFalse(harness.messenger.handles(STATE_CHANNEL))
    }

    @Test
    fun `the session clock is carried only over a stored snapshot`() {
        harness.attachedTo(harness.awg)
        harness.listen()
        harness.awg.reply(ServiceEvent.STATUS, TunnelState.CONNECTED.status(5))
        val at = SystemClock.elapsedRealtime()

        advance(60_000)
        harness.plugin.requestStatus()

        assertEquals(60_005L + (SystemClock.elapsedRealtime() - at - 60_000), harness.lastStatus()["connectedForMillis"])
    }

    private fun linksChanged() {
        val connectivity = harness.app.connectivity()
        shadowOf(connectivity).networkCallbacks.toList().forEach { it.onLinkPropertiesChanged(ShadowNetwork.newInstance(41), LinkProperties()) }
        idle()
    }

    @Test
    fun `a shared port is named at the phone's address of now`() {
        var address = "192.168.1.5"
        harness.plugin.neighbourAddresses = { listOfNotNull(address.takeIf(String::isNotEmpty)?.let { NeighbourAddress(it, "wifi") }) }
        harness.attachedTo(harness.awg)
        harness.listen()
        harness.awg.reply(ServiceEvent.STATUS, TunnelState.CONNECTED.status { putString(ChannelKeys.PROXY_LISTENING, "0.0.0.0:1080") })
        assertEquals("192.168.1.5", (harness.lastStatus()["proxy"] as Map<*, *>)["reachable"])

        address = "192.168.1.6"
        linksChanged()
        assertEquals("192.168.1.6", (harness.lastStatus()["proxy"] as Map<*, *>)["reachable"])
        val told = harness.events().size
        linksChanged()
        assertEquals("the same address is not told again", told, harness.events().size)

        address = ""
        linksChanged()
        assertFalse((harness.lastStatus()["proxy"] as Map<*, *>).containsKey("reachable"))
    }

    @Test
    fun `a hotspot turned on or off renames the shared port`() {
        var address = "192.168.1.5"
        harness.plugin.neighbourAddresses = { listOfNotNull(address.takeIf(String::isNotEmpty)?.let { NeighbourAddress(it, "wifi") }) }
        harness.attachedTo(harness.awg)
        harness.listen()
        harness.awg.reply(ServiceEvent.STATUS, TunnelState.CONNECTED.status { putString(ChannelKeys.PROXY_LISTENING, "0.0.0.0:1080") })

        for ((action, next) in TETHERING_ACTIONS.zip(listOf("192.168.43.1", "10.42.0.1"))) {
            address = next
            harness.app.sendBroadcast(Intent(action))
            idle()
            assertEquals(action, next, (harness.lastStatus()["proxy"] as Map<*, *>)["reachable"])
        }
    }

    @Test
    fun `a port heard only on the device is not told about addresses`() {
        harness.plugin.neighbourAddresses = { listOf(NeighbourAddress("192.168.1.5", "wifi")) }
        harness.attachedTo(harness.awg)
        harness.listen()
        harness.awg.reply(ServiceEvent.STATUS, TunnelState.CONNECTED.status { putString(ChannelKeys.PROXY_LISTENING, "127.0.0.1:1080") })
        val told = harness.events().size

        linksChanged()

        assertEquals(told, harness.events().size)
    }

    @Test
    fun `the addresses a shared port would take are told with no session`() {
        harness.plugin.neighbourAddresses = {
            listOf(NeighbourAddress("192.168.1.5", "wifi"), NeighbourAddress("192.168.42.129", "ethernet"))
        }

        val told = harness.plugin.shareAddresses().map { it.address to it.transport }

        assertEquals(listOf("192.168.1.5" to "wifi", "192.168.42.129" to "ethernet"), told)
    }

    private fun runCatchingCode(block: () -> Unit): String? = try {
        block()
        null
    } catch (e: io.verqis.client.flutter.pigeon.FlutterError) {
        e.code
    }

    @Test
    fun `a process dying while it stops leaves the tunnel down without an error`() {
        harness.attachedTo(harness.awg)
        harness.listen()
        harness.awg.reply(ServiceEvent.STATUS, TunnelState.DISCONNECTING.status())

        harness.system.kill(ServiceOwner.AWG)
        harness.plugin.requestStatus()
        idle()

        assertEquals("disconnected", harness.lastStatus()["state"])
        assertTrue(harness.events().none { it is StreamEvent.Failure })
    }
}
