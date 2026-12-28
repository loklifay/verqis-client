package io.verqis.client.service

import android.os.Bundle
import io.verqis.client.protocol.TunnelState
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
internal class TunnelServiceReconfigureTest : ServiceTest() {

    private fun Harness<*>.reconfigure(config: String = DEFAULT_CONFIG, request: Int = 1) =
        send(ServiceAction.RECONFIGURE, Bundle().apply {
            putInt(ChannelKeys.RECONFIGURE_REQUEST, request)
            putString(ChannelKeys.RECONFIGURE_CONFIG, config)
        })

    private fun Harness<*>.answers(): List<Boolean> =
        events(ServiceEvent.RECONFIGURED).map { it.getBoolean(ChannelKeys.RECONFIGURED) }

    @Test
    fun `a change taken is answered taken`() {
        val tunnel = awgService()
        tunnel.connectAndWait()

        tunnel.reconfigure()

        waitUntil("an answer") { tunnel.answers().isNotEmpty() }
        assertEquals(listOf(true), tunnel.answers())
        assertEquals(1, tunnel.events(ServiceEvent.RECONFIGURED).single().getInt(ChannelKeys.RECONFIGURE_REQUEST))
    }

    @Test
    fun `a change the engine took after the stop is not taken`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        awg.applyGate.close()

        tunnel.reconfigure()
        waitUntil("the engine taking the change") { awg.applyGate.entered.get() == 1 }
        tunnel.disconnect()
        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
        awg.applyGate.open()

        waitUntil("an answer") { tunnel.answers().isNotEmpty() }
        assertEquals(listOf(false), tunnel.answers())
    }

    @Test
    fun `a change taken for a session that was replaced is not taken`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        awg.applyGate.close()

        tunnel.reconfigure()
        waitUntil("the engine taking the change") { awg.applyGate.entered.get() == 1 }
        tunnel.disconnect()
        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
        tunnel.connectAndWait()
        awg.applyGate.open()

        waitUntil("an answer") { tunnel.answers().isNotEmpty() }
        assertEquals(listOf(false), tunnel.answers())
    }

    @Test
    fun `a change that waited for another one is not applied to the session raised meanwhile`() {
        val tunnel = awgService()
        tunnel.connectAndWait("""{"protocol":"awg","description":"A"}""")
        awg.applyGate.close()
        tunnel.reconfigure("""{"protocol":"awg","description":"A1"}""", request = 1)
        waitUntil("the engine taking the first change") { awg.applyGate.entered.get() == 1 }

        tunnel.reconfigure("""{"protocol":"awg","description":"A2"}""", request = 2)
        tunnel.disconnect()
        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
        tunnel.connectAndWait("""{"protocol":"awg","description":"B"}""")
        awg.applyGate.open()

        waitUntil("both answers") { tunnel.answers().size == 2 }
        assertEquals(listOf(false, false), tunnel.answers())
        assertEquals(1, awg.applies.get())
        settle()
        assertEquals("B", JSONObject(dependencies.record.text).getString("description"))
    }

    @Test
    fun `a change to another server clears the silence and becomes the last config`() {
        val tunnel = awgService()
        tunnel.connectAndWait("""{"protocol":"awg","description":"A","sessionServerId":"a","sessionConfigDigest":"1"}""")
        val next = """{"protocol":"awg","description":"B","sessionServerId":"b","sessionConfigDigest":"2"}"""

        tunnel.reconfigure(next)

        waitUntil("an answer") { tunnel.answers().isNotEmpty() }
        assertEquals(listOf(true), tunnel.answers())
        val status = tunnel.statuses().last()
        assertEquals("b", status.getString(ChannelKeys.SESSION_SERVER_ID))
        assertEquals("B", status.getString(ChannelKeys.SESSION_NAME))
        assertEquals("2", status.getString(ChannelKeys.CONFIG_DIGEST))
        assertFalse(status.getBoolean(ChannelKeys.UNANSWERED))
        waitUntil("the record") { dependencies.record.text == next }
        assertEquals("B", JSONObject(dependencies.record.text).getString("description"))
    }

    @Test
    fun `a change taken is what the status reads the session from`() {
        val tunnel = awgService()
        tunnel.connectAndWait(
            """{"protocol":"awg","sessionServerId":"a","dns1":"1.1.1.1","dnsTransport":"https",""" +
                """"awg_config_data":{"allowed_ips":["0.0.0.0/0","::/0"],"client_ip":"10.8.1.2/32"}}"""
        )
        assertEquals("block", tunnel.statuses().last().getString(ChannelKeys.SESSION_IPV6))

        tunnel.reconfigure(
            """{"protocol":"awg","sessionServerId":"a","dns1":"9.9.9.9",""" +
                """"awg_config_data":{"allowed_ips":["0.0.0.0/0"],"client_ip":"10.8.1.2/32"}}"""
        )

        waitUntil("an answer") { tunnel.answers().isNotEmpty() }
        val status = tunnel.statuses().last()
        assertEquals("bypass", status.getString(ChannelKeys.SESSION_IPV6))
        assertEquals("9.9.9.9", status.getString(ChannelKeys.SESSION_RESOLVER_ADDRESS))
        assertEquals("", status.getString(ChannelKeys.SESSION_RESOLVER_TRANSPORT))
        assertEquals("awg", status.getString(ChannelKeys.SESSION_PROTOCOL))
    }

    @Test
    fun `the network the session stands on marked trusted lowers it by rule`() {
        val tunnel = awgService()
        tunnel.connectAndWait(link = linkProperties(address = "192.168.1.10/24", gateway = "192.168.1.1"))
        val trusted = JSONArray().put(fingerprintEntry(wifiFingerprint(gateway = "192.168.1.1")))

        tunnel.reconfigure(JSONObject(DEFAULT_CONFIG).put("trustedNetworks", trusted).toString())

        waitUntil("lowered by the rule") { tunnel.lastStatus() == TunnelState.DISCONNECTED }
        assertEquals(listOf(true), tunnel.answers())
        assertTrue(tunnel.statuses().last().getBoolean(ChannelKeys.DOWN_BY_RULE))
    }

    @Test
    fun `the network the tunnel was lowered on no longer trusted brings it back`() {
        val tunnel = awgService()
        tunnel.connectAndWait(link = linkProperties(address = "192.168.1.10/24", gateway = "192.168.1.1"))
        val trusted = JSONArray().put(fingerprintEntry(wifiFingerprint(gateway = "192.168.1.1")))
        tunnel.reconfigure(JSONObject(DEFAULT_CONFIG).put("trustedNetworks", trusted).toString())
        waitUntil("lowered by the rule") { tunnel.lastStatus() == TunnelState.DISCONNECTED }

        tunnel.reconfigure(request = 2)

        waitUntil("back") { tunnel.lastStatus() == TunnelState.CONNECTED }
        assertEquals(listOf(true, true), tunnel.answers())
        assertFalse(tunnel.statuses().last().getBoolean(ChannelKeys.DOWN_BY_RULE))
    }

    @Test
    fun `a change while the tunnel is held down keeps it down and is what the return raises`() {
        val tunnel = awgService()
        tunnel.connectAndWait(link = linkProperties(address = "192.168.1.10/24", gateway = "192.168.1.1"))
        val trusted = JSONArray().put(fingerprintEntry(wifiFingerprint(gateway = "192.168.1.1")))
        tunnel.reconfigure(JSONObject(DEFAULT_CONFIG).put("trustedNetworks", trusted).toString())
        waitUntil("lowered by the rule") { tunnel.lastStatus() == TunnelState.DISCONNECTED }
        val next = JSONObject(DEFAULT_CONFIG).put("trustedNetworks", trusted).put("description", "B").toString()

        tunnel.reconfigure(next, request = 2)

        waitUntil("both answers") { tunnel.answers().size == 2 }
        assertEquals(listOf(true, true), tunnel.answers())
        assertEquals(TunnelState.DISCONNECTED, tunnel.lastStatus())
        waitUntil("the record") { dependencies.record.text == next }
    }

    private val homeLink = linkProperties(address = "192.168.1.10/24", gateway = "192.168.1.1")
    private val home = JSONArray().put(fingerprintEntry(wifiFingerprint(gateway = "192.168.1.1")))

    /** Held down by the trusted network, which then drops out of sight for a moment. */
    private fun Harness<*>.heldDownOutOfSight() {
        connectAndWait(link = homeLink)
        reconfigure(JSONObject(DEFAULT_CONFIG).put("trustedNetworks", home).toString())
        waitUntil("lowered by the rule") { lastStatus() == TunnelState.DISCONNECTED }
        service.underlay.networkCallback.onLost(NETWORK_ONE)
        idle()
    }

    @Test
    fun `a change while the trusted network is out of sight keeps the tunnel down`() {
        val tunnel = awgService()
        tunnel.heldDownOutOfSight()

        tunnel.reconfigure(JSONObject(DEFAULT_CONFIG).put("trustedNetworks", home).put("description", "B").toString(), request = 2)
        settle()
        tunnel.network(NETWORK_ONE, link = homeLink)
        settle()

        assertEquals(listOf(true, true), tunnel.answers())
        assertEquals(TunnelState.DISCONNECTED, tunnel.state)
        assertEquals(1, awg.starts.get())
    }

    @Test
    fun `a change dropping the rule out of sight of the network brings the tunnel back`() {
        val tunnel = awgService()
        tunnel.heldDownOutOfSight()

        tunnel.reconfigure(request = 2)
        tunnel.network(NETWORK_ONE, link = homeLink)

        waitUntil("back") { tunnel.state == TunnelState.CONNECTED && awg.starts.get() == 2 }
    }

    @Test
    fun `a change without a session is not taken`() {
        val tunnel = awgService()

        tunnel.reconfigure()

        assertEquals(listOf(false), tunnel.answers())
        assertEquals(0, awg.applies.get())
    }
}
