package io.verqis.client.service

import android.os.Bundle
import io.verqis.client.XrayService
import io.verqis.client.protocol.LiveAnswer
import io.verqis.client.protocol.TunnelState
import io.verqis.client.util.NETWORK_SERVER_SETTLE_MILLIS
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf

private val CELLULAR = capabilities(wifi = false, cellular = true, metered = true)
private val CELLULAR_LINK = linkProperties(address = "100.64.0.2/32", mtu = 1500)
private val WIFI_LINK = linkProperties(address = "192.168.1.10/24", gateway = "192.168.1.1")

/** Moves of a session between servers: what each is raised with, and what takes a move back. */
@RunWith(RobolectricTestRunner::class)
internal class TunnelServiceSwitchTest : ServiceTest() {

    private fun server(id: String, protocol: String = "awg"): JSONObject =
        JSONObject().put("protocol", protocol).put("description", id.uppercase()).put("sessionServerId", id)

    private fun onWifi(target: JSONObject): JSONArray = JSONArray().put(JSONObject().put("transport", "wifi").put("config", target))

    private fun Harness<*>.onCellular(config: JSONObject) {
        connect(config.toString())
        network(NETWORK_ONE, CELLULAR, CELLULAR_LINK)
        waitUntil("connected") { state == TunnelState.CONNECTED && lastStatus() == TunnelState.CONNECTED }
    }

    private fun Harness<*>.serverId(): String? = statuses().last().getString(ChannelKeys.SESSION_SERVER_ID)

    /** A base raised at the address that answered, left for a network's server and returned to. */
    private fun Harness<*>.leaveAndReturn() {
        awg.restartFails = false
        val base = server("a").put("hostName", "vpn.example").put("answeringAddress", "198.51.100.8").put("networkServers", onWifi(server("b")))
        onCellular(base)
        arrive(NETWORK_TWO, capabilities(), WIFI_LINK)
        advance(NETWORK_SERVER_SETTLE_MILLIS)
        waitUntil("the server of the network") { serverId() == "b" && lastStatus() == TunnelState.CONNECTED }
        arrive(NETWORK_THREE, CELLULAR, CELLULAR_LINK)
        advance(NETWORK_SERVER_SETTLE_MILLIS)
        waitUntil("back to the base") { serverId() == "a" && lastStatus() == TunnelState.CONNECTED }
    }

    @Test
    fun `a return to the base that raises it again looks its name up`() {
        val tunnel = awgService()
        awg.applyAnswer = LiveAnswer.UNKNOWN

        tunnel.leaveAndReturn()

        assertEquals(listOf("A", "B", "A"), awg.startNames.toList())
        assertEquals(listOf("198.51.100.8", "", ""), awg.startConfigs.map { it.optString("answeringAddress") })
        assertEquals("vpn.example", awg.startConfigs.last().getString("hostName"))
    }

    @Test
    fun `a live return to the base looks its name up`() {
        val tunnel = awgService()

        tunnel.leaveAndReturn()

        assertEquals(listOf("B", "A"), awg.appliedConfigs.map { it.getString("description") })
        assertFalse(awg.appliedConfigs.last().has("answeringAddress"))
    }

    private val handoff: MemoryHandoff get() = dependencies.handoff

    /** The network asks for a server of another process, whose config is still being sealed. */
    private fun Harness<*>.sealingSwitch() {
        onCellular(server("a").put("networkServers", onWifi(server("x", "xray"))))
        shadowOf(app).clearStartedServices()
        handoff.sealGate.close()
        network(NETWORK_TWO, capabilities(), WIFI_LINK)
        advance(NETWORK_SERVER_SETTLE_MILLIS)
        waitUntil("the config sealing") { handoff.sealGate.entered.get() == 1 }
        assertEquals("the session stands meanwhile", TunnelState.CONNECTED, state)
    }

    private fun sealed() {
        handoff.sealGate.open()
        settle()
    }

    private fun assertNothingLeft() {
        val started = generateSequence { shadowOf(app).nextStartedService }.map { it.component?.className }.toList()
        assertFalse(XrayService::class.java.name in started)
        assertTrue("the sealed config is let go", handoff.configs.isEmpty())
        assertNull(dependencies.record.document.switching)
    }

    @Test
    fun `a stop while the config of a switch is sealed leaves the tunnel down`() {
        val tunnel = awgService()
        tunnel.sealingSwitch()

        tunnel.disconnect()
        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
        sealed()

        assertEquals(TunnelState.DISCONNECTED, tunnel.state)
        assertNothingLeft()
    }

    @Test
    fun `a start while the config of a switch is sealed is the session that stands`() {
        val tunnel = awgService()
        tunnel.sealingSwitch()

        tunnel.disconnect()
        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
        tunnel.connectAndWait(server("c").toString(), NETWORK_TWO, WIFI_LINK)
        sealed()

        assertEquals("c", tunnel.serverId())
        assertEquals(TunnelState.CONNECTED, tunnel.state)
        assertNothingLeft()
    }

    @Test
    fun `a hand on the tunnel while the config of a switch is sealed keeps the server`() {
        val tunnel = awgService()
        tunnel.sealingSwitch()

        tunnel.send(ServiceAction.HOLD_NETWORK_RULES)
        sealed()

        assertEquals("a", tunnel.serverId())
        assertEquals(TunnelState.CONNECTED, tunnel.state)
        assertNothingLeft()
    }

    @Test
    fun `a network left while the config of a switch is sealed keeps the server`() {
        val tunnel = awgService()
        awg.restartFails = false
        tunnel.sealingSwitch()

        tunnel.arrive(NETWORK_THREE, CELLULAR, CELLULAR_LINK)
        advance(NETWORK_SERVER_SETTLE_MILLIS)
        sealed()

        assertEquals("a", tunnel.serverId())
        assertEquals(TunnelState.CONNECTED, tunnel.state)
        assertNothingLeft()
    }

    @Test
    fun `rules replaced while the config of a switch is sealed choose the server again`() {
        val tunnel = awgService()
        tunnel.sealingSwitch()

        tunnel.send(ServiceAction.NETWORK_SERVERS, Bundle().apply {
            putString(ChannelKeys.NETWORK_SERVERS, onWifi(server("b")).toString())
        })
        sealed()

        waitUntil("the server of the new rules") { tunnel.serverId() == "b" }
        assertEquals(1, awg.starts.get())
        assertNothingLeft()
    }

    @Test
    fun `a session changed while the config of a switch is sealed is judged again and switched`() {
        val tunnel = awgService()
        tunnel.sealingSwitch()

        tunnel.send(ServiceAction.RECONFIGURE, Bundle().apply {
            putInt(ChannelKeys.RECONFIGURE_REQUEST, 1)
            putString(ChannelKeys.RECONFIGURE_CONFIG, server("a").put("mtu", 1280).put("networkServers", onWifi(server("x", "xray"))).toString())
        })
        waitUntil("the change taken") { tunnel.events(ServiceEvent.RECONFIGURED).isNotEmpty() }
        sealed()

        waitUntil("the session lowered") { tunnel.state == TunnelState.DISCONNECTED }
        val handed = JSONObject(handoff.configs.values.single())
        assertEquals("x", handed.getString("sessionServerId"))
        assertEquals(1280, JSONObject(handed.getJSONObject("networkBase").getString("config")).getInt("mtu"))
    }

    @Test
    fun `a service gone while the config of a switch is sealed lets the config go`() {
        val tunnel = awgHarness()
        tunnel.sealingSwitch()

        tunnel.destroy()
        settle(500)
        sealed()

        assertNothingLeft()
    }
}
