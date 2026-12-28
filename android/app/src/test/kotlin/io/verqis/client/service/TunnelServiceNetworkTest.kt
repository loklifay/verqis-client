package io.verqis.client.service

import android.Manifest
import android.content.ComponentName
import android.content.Intent
import android.net.ConnectivityManager
import android.net.ConnectivityManager.NetworkCallback
import android.net.Network
import android.os.Bundle
import io.verqis.client.AwgService
import io.verqis.client.XrayService
import io.verqis.client.protocol.ErrorCode
import io.verqis.client.protocol.InterfaceMemo
import io.verqis.client.protocol.TunnelState
import io.verqis.client.util.NETWORK_SERVER_SETTLE_MILLIS
import kotlinx.coroutines.runBlocking
import java.net.UnknownHostException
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

@RunWith(RobolectricTestRunner::class)
internal class TunnelServiceNetworkTest : ServiceTest() {

    private val manager: ConnectivityManager get() = app.getSystemService(ConnectivityManager::class.java)

    private fun callbacksOf(kind: String): List<NetworkCallback> =
        shadowOf(manager).networkCallbacks.filter { it.javaClass.name.contains(kind) }

    private fun rulesConfig(target: JSONObject, network: JSONObject? = null): String {
        val entry = JSONObject().put("transport", "wifi").put("config", target)
        network?.let { entry.put("network", it) }
        return JSONObject()
            .put("protocol", "awg")
            .put("description", "A")
            .put("sessionServerId", "a")
            .put("networkServers", JSONArray().put(entry))
            .toString()
    }

    /** A portal network as Android 10 and later bring it: what it is, then whether this app may use it. */
    private fun NetworkCallback.portal(network: Network) {
        onCapabilitiesChanged(network, capabilities(validated = false, portal = true))
        onBlockedStatusChanged(network, false)
    }

    private val serverB = JSONObject().put("protocol", "awg").put("description", "B").put("sessionServerId", "b")

    private fun Harness<*>.onCellular(config: String) {
        connect(config)
        network(NETWORK_ONE, CELLULAR, CELLULAR_LINK)
        waitUntil("connected") { state == TunnelState.CONNECTED && lastStatus() == TunnelState.CONNECTED }
    }

    private fun Harness<*>.judged(network: Network, capabilities: android.net.NetworkCapabilities, link: android.net.LinkProperties) {
        network(network, capabilities, link)
        advance(NETWORK_SERVER_SETTLE_MILLIS)
        settle()
    }

    /** A choice made while the arrival still reconnects raises the session anew instead of changing it live. */
    private fun Harness<*>.judgedOnceReconnected(network: Network, capabilities: android.net.NetworkCapabilities, link: android.net.LinkProperties) {
        val before = awg.tunnelRestarts.get()
        network(network, capabilities, link)
        waitUntil("reconnected") {
            awg.tunnelRestarts.get() > before && state == TunnelState.CONNECTED && lastStatus() == TunnelState.CONNECTED
        }
        settle()
        advance(NETWORK_SERVER_SETTLE_MILLIS)
        settle()
    }

    @Test
    fun `a trusted network lowers the tunnel by rule and keeps the service`() {
        val trusted = JSONArray().put(fingerprintEntry(wifiFingerprint(gateway = "192.168.1.1")))
        val tunnel = awgService()
        tunnel.onCellular(JSONObject(DEFAULT_CONFIG).put("trustedNetworks", trusted).toString())
        val before = tunnel.statuses().size

        tunnel.network(NETWORK_TWO, capabilities(), WIFI_LINK)
        waitUntil("disconnected") { tunnel.lastStatus() == TunnelState.DISCONNECTED }

        val after = tunnel.statuses().drop(before)
        assertEquals(TunnelState.CONNECTED, TunnelState.of(after.first()))
        assertTrue(after.first().getBoolean(ChannelKeys.DOWN_BY_RULE))
        assertTrue(after.last().getBoolean(ChannelKeys.DOWN_BY_RULE))
        tunnel.service.onUnbind(Intent())
        idle()
        assertFalse(shadowOf(tunnel.service).isStoppedBySelf)
    }

    private fun Harness<*>.returnFromTrustedFails() {
        val trusted = JSONArray().put(fingerprintEntry(wifiFingerprint(gateway = "192.168.1.1")))
        onCellular(JSONObject(DEFAULT_CONFIG).put("trustedNetworks", trusted).toString())
        network(NETWORK_TWO, capabilities(), WIFI_LINK)
        waitUntil("lowered by the rule") { state == TunnelState.DISCONNECTED }
        awg.startFailure = UnknownHostException("No resolver answers yet")

        network(NETWORK_THREE, CELLULAR, CELLULAR_LINK)
        waitUntil("the return failed") { awg.starts.get() == 2 && state == TunnelState.DISCONNECTED }
        awg.startFailure = null
        service.onUnbind(Intent())
        idle()
    }

    @Test
    fun `a return from a trusted network that failed is tried again`() {
        val tunnel = awgService()
        tunnel.returnFromTrustedFails()
        assertFalse("the return keeps the service", shadowOf(tunnel.service).isStoppedBySelf)

        advance(5_000L)

        waitUntil("the tunnel back") { awg.starts.get() == 3 && tunnel.state == TunnelState.CONNECTED }
    }

    @Test
    fun `a stop by hand ends the return that failed`() {
        val tunnel = awgService()
        tunnel.returnFromTrustedFails()

        app.sendBroadcast(Intent(TunnelActions.DISCONNECT).setPackage(app.packageName))
        idle()
        advance(120_000L)
        settle()

        assertEquals(2, awg.starts.get())
        assertTrue(shadowOf(tunnel.service).isStoppedBySelf)
    }

    private fun Harness<*>.returnFindsRecordShut() {
        val trusted = JSONArray().put(fingerprintEntry(wifiFingerprint(gateway = "192.168.1.1")))
        onCellular(JSONObject(DEFAULT_CONFIG).put("trustedNetworks", trusted).toString())
        network(NETWORK_TWO, capabilities(), WIFI_LINK)
        waitUntil("lowered by the rule") { state == TunnelState.DISCONNECTED }
        settle()
        dependencies.record.unreadable = true

        network(NETWORK_THREE, CELLULAR, CELLULAR_LINK)
        settle()
        assertEquals(1, awg.starts.get())
        dependencies.record.unreadable = false
        service.onUnbind(Intent())
        idle()
    }

    @Test
    fun `a return that found the record shut is tried again once it opens`() {
        val tunnel = awgService()
        tunnel.returnFindsRecordShut()
        assertFalse("the return keeps the service", shadowOf(tunnel.service).isStoppedBySelf)

        advance(5_000L)
        tunnel.network(NETWORK_THREE, CELLULAR, CELLULAR_LINK)

        waitUntil("the tunnel back") { awg.starts.get() == 2 && tunnel.state == TunnelState.CONNECTED }
    }

    @Test
    fun `a stop by hand ends the return that found the record shut`() {
        val tunnel = awgService()
        tunnel.returnFindsRecordShut()

        app.sendBroadcast(Intent(TunnelActions.DISCONNECT).setPackage(app.packageName))
        idle()
        advance(120_000L)
        settle()

        assertEquals(1, awg.starts.get())
        assertTrue(shadowOf(tunnel.service).isStoppedBySelf)
    }

    @Test
    fun `a return after a portal that failed is tried again`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        val reachability = callbacksOf("UnderlyingReachability").single()
        reachability.portal(NETWORK_ONE)
        waitUntil("lowered for the portal") { tunnel.state == TunnelState.DISCONNECTED }
        awg.startFailure = UnknownHostException("No resolver answers yet")

        reachability.onCapabilitiesChanged(NETWORK_ONE, capabilities())
        waitUntil("the return failed") { awg.starts.get() == 2 && tunnel.state == TunnelState.DISCONNECTED }
        awg.startFailure = null
        advance(5_000L)

        waitUntil("the tunnel back") { awg.starts.get() == 3 && tunnel.state == TunnelState.CONNECTED }
    }

    @Test
    fun `a new mask on the same network enters and leaves a trusted network`() {
        val trusted = JSONArray().put(fingerprintEntry(wifiFingerprint(subnet = "192.168.1.0/25", gateway = "192.168.1.1")))
        val tunnel = awgService()
        tunnel.connectAndWait(JSONObject(DEFAULT_CONFIG).put("trustedNetworks", trusted).toString(), link = WIFI_LINK)

        tunnel.network(NETWORK_ONE, capabilities(), linkProperties(address = "192.168.1.10/25", gateway = "192.168.1.1"))
        advance(1_000L)
        waitUntil("lowered by the rule") { tunnel.lastStatus() == TunnelState.DISCONNECTED }
        assertTrue(tunnel.statuses().last().getBoolean(ChannelKeys.DOWN_BY_RULE))

        tunnel.network(NETWORK_ONE, capabilities(), WIFI_LINK)
        advance(1_000L)
        waitUntil("back from the rule") { tunnel.lastStatus() == TunnelState.CONNECTED }
        assertFalse(tunnel.statuses().last().getBoolean(ChannelKeys.DOWN_BY_RULE))
        assertEquals(2, awg.starts.get())
    }

    @Test
    fun `a new mask on the same network is judged for its server`() {
        val tunnel = awgService()
        awg.restartFails = false
        val exact = fingerprintEntry(wifiFingerprint(subnet = "192.168.1.0/25", gateway = "192.168.1.1"))
        tunnel.connectAndWait(rulesConfig(serverB, exact), link = WIFI_LINK)
        advance(NETWORK_SERVER_SETTLE_MILLIS)
        settle()
        assertEquals(0, awg.applies.get())

        tunnel.network(NETWORK_ONE, capabilities(), linkProperties(address = "192.168.1.10/25", gateway = "192.168.1.1"))
        advance(1_000L)
        advance(NETWORK_SERVER_SETTLE_MILLIS)

        waitUntil("the server of the network") { tunnel.statuses().last().getString(ChannelKeys.SESSION_SERVER_ID) == "b" }
        assertEquals(1, awg.applies.get())
        assertEquals(1, awg.starts.get())
    }

    @Test
    fun `a trusted network under always-on keeps the tunnel`() {
        val trusted = JSONArray().put(fingerprintEntry(wifiFingerprint(gateway = "192.168.1.1")))
        val tunnel = awgService()
        tunnel.onCellular(JSONObject(DEFAULT_CONFIG).put("trustedNetworks", trusted).toString())
        tunnel.service.alwaysOnForTest = true
        awg.calls.clear()

        tunnel.network(NETWORK_TWO, capabilities(), WIFI_LINK)
        settle()

        assertEquals(TunnelState.CONNECTED, tunnel.state)
        assertEquals(0, awg.stops.get())
        waitUntil("the session carried onto the new network") { "refreshBypassReach" in awg.calls }
    }

    @Test
    fun `a portal lowers the tunnel until the network is validated`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        val reachability = callbacksOf("UnderlyingReachability").single()
        val before = tunnel.statuses().size

        reachability.portal(NETWORK_ONE)
        waitUntil("lowered for the portal") { tunnel.lastStatus() == TunnelState.DISCONNECTED }
        val portal = tunnel.statuses().drop(before)
        assertEquals(TunnelState.CONNECTED, TunnelState.of(portal.first()))
        assertTrue(portal.first().getBoolean(ChannelKeys.DOWN_FOR_PORTAL))
        tunnel.service.onUnbind(Intent())
        idle()
        assertFalse(shadowOf(tunnel.service).isStoppedBySelf)

        tunnel.service.onRebind(Intent())
        tunnel.send(ServiceAction.REGISTER_CLIENT, Bundle().apply { putString(ChannelKeys.CLIENT_NAME, ChannelKeys.SCREEN_CLIENT) })
        reachability.onCapabilitiesChanged(NETWORK_ONE, capabilities())
        tunnel.network(NETWORK_ONE)
        waitUntil("raised again") { tunnel.lastStatus() == TunnelState.CONNECTED }
        assertFalse(tunnel.statuses().last().getBoolean(ChannelKeys.DOWN_FOR_PORTAL))
        assertEquals(2, awg.starts.get())
    }

    @Test
    fun `a portal told while the session came up lowers it once it is up`() {
        val tunnel = awgService()
        awg.announces = false
        tunnel.connect()
        tunnel.network(NETWORK_ONE)
        waitUntil("raising") { awg.starts.get() == 1 }
        val reachability = callbacksOf("UnderlyingReachability").single()
        reachability.portal(NETWORK_ONE)
        settle()
        assertEquals(TunnelState.CONNECTING, tunnel.state)

        awg.announces = true
        awg.handshakeArrives()
        waitUntil("lowered for the portal") { tunnel.lastStatus() == TunnelState.DISCONNECTED }
        assertTrue(tunnel.statuses().last().getBoolean(ChannelKeys.DOWN_FOR_PORTAL))

        reachability.onCapabilitiesChanged(NETWORK_ONE, capabilities())
        tunnel.network(NETWORK_ONE)
        waitUntil("raised again") { tunnel.lastStatus() == TunnelState.CONNECTED }
        settle()
        assertEquals(2, awg.starts.get())
    }

    @Test
    fun `a stop asked behind a portal is not undone once the network is validated`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        val reachability = callbacksOf("UnderlyingReachability").single()
        reachability.portal(NETWORK_ONE)
        waitUntil("lowered for the portal") { tunnel.lastStatus() == TunnelState.DISCONNECTED }

        tunnel.disconnect()
        settle()
        reachability.onCapabilitiesChanged(NETWORK_ONE, capabilities())
        settle()

        assertEquals(TunnelState.DISCONNECTED, tunnel.state)
        assertFalse(tunnel.statuses().last().getBoolean(ChannelKeys.DOWN_FOR_PORTAL))
        assertEquals(1, awg.starts.get())
    }

    @Test
    fun `a revoke behind a portal is not undone once the network is validated`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        val reachability = callbacksOf("UnderlyingReachability").single()
        reachability.portal(NETWORK_ONE)
        waitUntil("lowered for the portal") { tunnel.lastStatus() == TunnelState.DISCONNECTED }

        tunnel.service.onRevoke()
        settle()
        reachability.onCapabilitiesChanged(NETWORK_ONE, capabilities())
        settle()

        assertEquals(TunnelState.DISCONNECTED, tunnel.state)
        assertEquals(1, awg.starts.get())
    }

    @Test
    fun `a network with a server of its own takes it live and back`() {
        val tunnel = awgService()
        // Every arrival somewhere takes the next rung of the ladder, and the second is a reconnect.
        awg.restartFails = false
        val config = rulesConfig(serverB)
        tunnel.onCellular(config)

        tunnel.network(NETWORK_TWO, capabilities(), WIFI_LINK)
        advance(NETWORK_SERVER_SETTLE_MILLIS - 1_000L)
        settle()
        assertEquals("not before the network settled", 0, awg.applies.get())
        advance(1_000L)
        waitUntil("the server of the network") { tunnel.statuses().last().getString(ChannelKeys.SESSION_SERVER_ID) == "b" }
        assertEquals(1, awg.applies.get())
        waitUntil("the record") { JSONObject(dependencies.record.text).optString("sessionServerId") == "b" }
        val last = JSONObject(dependencies.record.text)
        assertEquals(JSONObject(config).getJSONArray("networkServers").toString(), last.getJSONArray("networkServers").toString())
        assertEquals("a", last.getJSONObject("networkBase").getString("sessionServerId"))
        val base = JSONObject(last.getJSONObject("networkBase").getString("config"))
        assertEquals("a", base.getString("sessionServerId"))
        assertFalse("the base carries the rules it was raised with", base.has("networkServers"))

        tunnel.judgedOnceReconnected(NETWORK_THREE, CELLULAR, CELLULAR_LINK)
        waitUntil("back to the base") { tunnel.statuses().last().getString(ChannelKeys.SESSION_SERVER_ID) == "a" }
        assertEquals(2, awg.applies.get())
        assertEquals(1, awg.starts.get())
    }

    @Test
    fun `a network naming another container of the server takes it and gives the old one back`() {
        val tunnel = awgService()
        awg.restartFails = false
        fun way(container: String) = JSONObject().put("protocol", "awg").put("description", "A")
            .put("sessionServerId", "a").put("sessionContainer", container)
        val rules = JSONArray().put(JSONObject().put("transport", "wifi").put("container", "road").put("config", way("road")))
        tunnel.onCellular(way("home").put("networkServers", rules).toString())
        fun Harness<*>.container() = statuses().last().getString(ChannelKeys.SESSION_CONTAINER)

        tunnel.network(NETWORK_TWO, capabilities(), WIFI_LINK)
        advance(NETWORK_SERVER_SETTLE_MILLIS)
        waitUntil("the container of the network") { tunnel.container() == "road" }
        val moved = tunnel.statuses().last()
        assertEquals("a", moved.getString(ChannelKeys.SESSION_BASE_SERVER_ID))
        assertEquals("home", moved.getString(ChannelKeys.SESSION_BASE_CONTAINER))
        assertTrue(moved.getBoolean(ChannelKeys.SESSION_MOVED_BY_NETWORK))
        val edit = Bundle().apply { putString(ChannelKeys.RECONFIGURE_CONFIG, way("road").put("networkServers", rules).toString()) }
        tunnel.send(ServiceAction.RECONFIGURE, edit)
        waitUntil("the edit") { awg.applies.get() == 2 }
        settle()
        assertEquals("home", tunnel.statuses().last().getString(ChannelKeys.SESSION_BASE_CONTAINER))

        tunnel.judgedOnceReconnected(NETWORK_THREE, CELLULAR, CELLULAR_LINK)
        waitUntil("back to the base") { tunnel.container() == "home" }
        assertEquals("", tunnel.statuses().last().getString(ChannelKeys.SESSION_BASE_SERVER_ID))
        assertEquals(3, awg.applies.get())
    }

    @Test
    fun `a container of another engine is raised by its own process within the server`() {
        val tunnel = awgService()
        val holding = Holding()
        tunnel.service.holdingForTest = { holding }
        val server = JSONObject().put("description", "A").put("sessionServerId", "a")
        val onXray = JSONObject(server.toString()).put("protocol", "xray").put("sessionContainer", "amnezia-xray")
        val rules = JSONArray().put(JSONObject().put("transport", "wifi").put("container", "amnezia-xray").put("config", onXray))
        tunnel.onCellular(server.put("protocol", "awg").put("sessionContainer", "amnezia-awg").put("networkServers", rules).toString())
        shadowOf(app).clearStartedServices()

        tunnel.judged(NETWORK_TWO, capabilities(), WIFI_LINK)
        waitUntil("the session lowered") { tunnel.state == TunnelState.DISCONNECTED }

        val started = switchStart()
        assertEquals(XrayService::class.java.name, started.component?.className)
        val handed = JSONObject(checkNotNull(dependencies.handoff.read(checkNotNull(started.getStringExtra(ChannelKeys.CONFIG_NAME)))))
        val base = JSONObject(handed.getJSONObject("networkBase").getString("config"))
        assertEquals("amnezia-xray", handed.getString("sessionContainer"))
        assertEquals("amnezia-awg", base.getString("sessionContainer"))
    }

    @Test
    fun `a network gone before it settled is not judged`() {
        val tunnel = awgService()
        tunnel.onCellular(rulesConfig(serverB))

        tunnel.network(NETWORK_TWO, capabilities(), WIFI_LINK)
        advance(NETWORK_SERVER_SETTLE_MILLIS / 2)
        tunnel.judged(NETWORK_THREE, CELLULAR, CELLULAR_LINK)

        assertEquals(0, awg.applies.get())
    }

    @Test
    fun `a hand on the tunnel holds the rules until another network`() {
        val tunnel = awgService()
        awg.restartFails = false
        tunnel.onCellular(rulesConfig(serverB))

        tunnel.network(NETWORK_TWO, capabilities(), WIFI_LINK)
        tunnel.send(ServiceAction.HOLD_NETWORK_RULES)
        advance(NETWORK_SERVER_SETTLE_MILLIS * 2)
        settle()
        assertEquals(0, awg.applies.get())

        tunnel.arrive(NETWORK_THREE, CELLULAR, CELLULAR_LINK)
        advance(NETWORK_SERVER_SETTLE_MILLIS)
        settle()
        assertEquals(0, awg.applies.get())
        tunnel.arrive(NETWORK_TWO, capabilities(), WIFI_LINK)
        advance(NETWORK_SERVER_SETTLE_MILLIS)
        waitUntil("the server of the network") { awg.applies.get() == 1 }
    }

    @Test
    fun `a network whose server runs in another process hands the session over under a hold`() {
        val tunnel = awgService()
        val holding = Holding()
        tunnel.service.holdingForTest = { holding }
        tunnel.onCellular(rulesConfig(JSONObject().put("protocol", "xray").put("description", "X").put("sessionServerId", "x")))
        shadowOf(app).clearStartedServices()

        tunnel.judged(NETWORK_TWO, capabilities(), WIFI_LINK)
        waitUntil("the session lowered") { tunnel.state == TunnelState.DISCONNECTED }

        val started = switchStart()
        assertEquals(XrayService::class.java.name, started.component?.className)
        assertEquals(AwgService::class.java.name, started.getStringExtra(TunnelExtras.HELD_BY))
        val handed = JSONObject(checkNotNull(dependencies.handoff.read(checkNotNull(started.getStringExtra(ChannelKeys.CONFIG_NAME)))))
        assertEquals("x", handed.getString("sessionServerId"))
        assertTrue(handed.has("networkServers"))
        waitUntil("the switch written apart") {
            dependencies.record.document.switching?.config?.text?.let { JSONObject(it).optString("protocol") } == "xray"
        }
        assertEquals("awg", JSONObject(dependencies.record.text).optString("protocol"))
        assertEquals(AwgService::class.java.name, started.getStringExtra(TunnelExtras.SWITCHED_FROM))
        val sessions = JSONArray(checkNotNull(started.getStringExtra(TunnelExtras.SESSIONS)))
        assertEquals("moved", sessions.getJSONObject(sessions.length() - 1).getString("end"))
        assertFalse(holding.closed)
        tunnel.service.onUnbind(Intent())
        idle()
        assertFalse("the hold keeps the service", shadowOf(tunnel.service).isStoppedBySelf)

        tunnel.service.onStartCommand(Intent(app, AwgService::class.java).setAction(TunnelActions.RELEASE_HOLD), 0, 9)
        idle()
        assertFalse("the switch waits for its answer", holding.closed)
        tunnel.answerSwitch(started, failed = false)
        assertTrue(holding.closed)
        assertTrue(shadowOf(tunnel.service).isStoppedBySelf)
        assertEquals(1, awg.starts.get())
    }

    @Test
    fun `a network whose server cannot be handed over to another process keeps the session where it is`() {
        val tunnel = awgService()
        val holding = Holding()
        tunnel.service.holdingForTest = { holding }
        val far = JSONObject().put("protocol", "xray").put("sessionServerId", "x")
            .put("description", "x".repeat(HandedConfig.INLINE_BYTES))
        tunnel.onCellular(rulesConfig(far))
        shadowOf(app).clearStartedServices()
        dependencies.handoff.refuses = true

        tunnel.judged(NETWORK_TWO, capabilities(), WIFI_LINK)
        waitUntil("the refusal told") { ErrorCode.REQUEST_TOO_LARGE.wire in tunnel.errors() }

        assertTrue(generateSequence { shadowOf(app).nextStartedService }.none { it.component?.className == XrayService::class.java.name })
        assertEquals(TunnelState.CONNECTED, tunnel.state)
        assertEquals(1, awg.starts.get())
        assertFalse(holding.closed)
        assertNull(dependencies.record.document.switching)
    }

    /** The network asks for a server of another process while the record does not open. */
    private fun Harness<*>.switchFindsRecordShut() {
        awg.restartFails = false
        onCellular(rulesConfig(JSONObject().put("protocol", "xray").put("description", "X").put("sessionServerId", "x")))
        settle()
        shadowOf(app).clearStartedServices()
        dependencies.record.unreadable = true
        judged(NETWORK_TWO, capabilities(), WIFI_LINK)
        assertEquals("the session stands meanwhile", TunnelState.CONNECTED, state)
        assertEquals("awg", JSONObject(dependencies.record.text).optString("protocol"))
        assertNull(dependencies.record.document.switching)
    }

    @Test
    fun `a switch that found the record shut waits for it and keeps the way back`() {
        val tunnel = awgService()
        tunnel.service.holdingForTest = { Holding() }
        tunnel.switchFindsRecordShut()

        dependencies.record.unreadable = false
        advance(5_000L)
        waitUntil("the session lowered") { tunnel.state == TunnelState.DISCONNECTED }
        assertEquals("a", JSONObject(dependencies.record.text).optString("sessionServerId"))
        tunnel.answerSwitch(switchStart(), failed = true)
        tunnel.network(NETWORK_TWO, capabilities(), WIFI_LINK)

        waitUntil("the session back") { awg.starts.get() == 2 && tunnel.lastStatus() == TunnelState.CONNECTED }
        assertEquals("a", awg.startConfigs.last().optString("sessionServerId"))
    }

    @Test
    fun `a switch whose record never opens leaves the session where it is`() {
        val tunnel = awgService()
        tunnel.switchFindsRecordShut()

        repeat(4) { advance(60_000L) }
        waitUntil("the sealed config let go") { dependencies.handoff.configs.isEmpty() }

        waitUntil("the reconnect of the network's change over") { tunnel.state == TunnelState.CONNECTED }
        assertEquals(1, awg.starts.get())
        assertNull(dependencies.record.document.switching)
    }

    /** The service that switched dies before the new owner answers, and always-on raises the device again. */
    private fun alwaysOnAfterUnansweredSwitch(): Harness<AwgService> {
        val source = awgHarness()
        source.switchedToXray(Holding())
        waitUntil("the switch written apart") { dependencies.record.document.switching != null }
        source.destroy()
        shadowOf(app).clearStartedServices()
        val tunnel = awgService()
        tunnel.service.onStartCommand(Intent(android.net.VpnService.SERVICE_INTERFACE), 0, 1)
        idle()
        return tunnel
    }

    @Test
    fun `always-on after a switch nobody answered raises the session left where the switch no longer applies`() {
        deviceOn(CELLULAR, CELLULAR_LINK)

        val tunnel = alwaysOnAfterUnansweredSwitch()
        tunnel.network(NETWORK_ONE, CELLULAR, CELLULAR_LINK)

        waitUntil("the session left raised again") { awg.starts.get() == 2 && tunnel.state == TunnelState.CONNECTED }
        assertTrue(generateSequence { shadowOf(app).nextStartedService }.none { it.component?.className == XrayService::class.java.name })
        waitUntil("the switch forgotten") { dependencies.record.document.switching == null }
        assertEquals("awg", JSONObject(dependencies.record.text).optString("protocol"))
    }

    /** Always-on takes the unanswered switch on Wi-Fi, and the new owner raises it from what always-on passed on. */
    private fun switchTakenByAlwaysOn(): Harness<XrayService> {
        deviceOn(capabilities(), WIFI_LINK)
        alwaysOnAfterUnansweredSwitch()
        val passed = generateSequence { shadowOf(app).nextStartedService }.toList()
            .single { it.component?.className == XrayService::class.java.name }
        val target = xrayService()
        target.service.onStartCommand(passed, 0, 1)
        idle()
        return target
    }

    @Test
    fun `always-on after a switch nobody answered takes it where the network still asks for it`() {
        val target = switchTakenByAlwaysOn()
        settle()
        assertEquals(1, awg.starts.get())
        assertEquals("awg", JSONObject(dependencies.record.text).optString("protocol"))

        target.network(NETWORK_TWO, capabilities(), WIFI_LINK)

        waitUntil("connected") { target.state == TunnelState.CONNECTED }
        waitUntil("the switch accepted") {
            dependencies.record.document.switching == null && JSONObject(dependencies.record.text).optString("protocol") == "xray"
        }
    }

    @Test
    fun `a taken switch that fails to come up leaves the session it switched from to the next start`() {
        xray.startFailure = UnknownHostException("No resolver answers yet")
        val target = switchTakenByAlwaysOn()
        target.network(NETWORK_TWO, capabilities(), WIFI_LINK)
        waitUntil("the switch failed") { xray.starts.get() == 1 && target.state == TunnelState.DISCONNECTED }
        settle()
        assertEquals("awg", JSONObject(dependencies.record.text).optString("protocol"))

        deviceOn(CELLULAR, CELLULAR_LINK)
        val again = awgService()
        again.service.onStartCommand(Intent(android.net.VpnService.SERVICE_INTERFACE), 0, 1)
        idle()
        again.network(NETWORK_ONE, CELLULAR, CELLULAR_LINK)

        waitUntil("the session left raised again") { awg.starts.get() == 2 && again.state == TunnelState.CONNECTED }
        waitUntil("the switch forgotten") { dependencies.record.document.switching == null }
        assertEquals("awg", JSONObject(dependencies.record.text).optString("protocol"))
    }

    private val switchTarget = JSONObject().put("protocol", "xray").put("description", "X").put("sessionServerId", "x").toString()
    private val switchLeft = KeptConfig(rulesConfig(JSONObject(switchTarget)), "left")

    /** The service a rule of the network switched to, started over the record the switch left. */
    private fun startedAsNewOwner(): Harness<XrayService> {
        dependencies.record.document = ConfigDocument(switchLeft, KeptSwitch(KeptConfig(switchTarget, startOrigin(switchTarget)), 7L))
        val tunnel = xrayService()
        tunnel.service.onStartCommand(
            Intent(app, XrayService::class.java)
                .putExtra(TunnelExtras.VPN_CONFIG, switchTarget)
                .putExtra(TunnelExtras.SWITCHED_FROM, AwgService::class.java.name)
                .putExtra(TunnelExtras.SWITCH_ATTEMPT, 7L),
            0,
            1
        )
        idle()
        settle()
        assertEquals(switchLeft, dependencies.record.document.accepted)
        return tunnel
    }

    private fun switchAccepted() =
        dependencies.record.document == ConfigDocument(KeptConfig(switchTarget, startOrigin(switchTarget)))

    @Test
    fun `the new owner of a switch makes it the accepted config once its session is up`() {
        val tunnel = startedAsNewOwner()

        tunnel.network(NETWORK_ONE)

        waitUntil("connected") { tunnel.state == TunnelState.CONNECTED }
        waitUntil("the switch accepted") { switchAccepted() }
    }

    @Test
    fun `a new owner that found the record shut keeps the config left in it until its session is up`() {
        dependencies.record.unreadable = true
        val tunnel = startedAsNewOwner()

        dependencies.record.unreadable = false
        tunnel.network(NETWORK_ONE)

        waitUntil("connected") { tunnel.state == TunnelState.CONNECTED }
        waitUntil("the switch accepted") { switchAccepted() }
    }

    private fun Harness<*>.switchedToXray(holding: Holding): Intent {
        service.holdingForTest = { holding }
        onCellular(rulesConfig(JSONObject().put("protocol", "xray").put("description", "X").put("sessionServerId", "x")))
        shadowOf(app).clearStartedServices()
        judged(NETWORK_TWO, capabilities(), WIFI_LINK)
        waitUntil("the session lowered") { state == TunnelState.DISCONNECTED }
        return switchStart()
    }

    /** Robolectric lists the binding that watches the new owner among the started services. */
    private fun switchStart(): Intent =
        generateSequence { shadowOf(app).nextStartedService }.toList().single { it.hasExtra(TunnelExtras.SWITCH_ATTEMPT) }

    private fun Harness<*>.answerSwitch(started: Intent, failed: Boolean) {
        service.onStartCommand(
            Intent(app, AwgService::class.java)
                .setAction(TunnelActions.SWITCH_ANSWERED)
                .putExtra(TunnelExtras.SWITCH_ATTEMPT, started.getLongExtra(TunnelExtras.SWITCH_ATTEMPT, 0L))
                .putExtra(TunnelExtras.SWITCH_FAILED, failed),
            0,
            10
        )
        idle()
    }

    @Test
    fun `an owner that started but did not connect gives the session back under the hold`() {
        val tunnel = awgService()
        val holding = Holding()
        val started = tunnel.switchedToXray(holding)

        tunnel.answerSwitch(started, failed = true)
        assertFalse("the hold waits for the session raised again", holding.closed)
        tunnel.network(NETWORK_TWO, capabilities(), WIFI_LINK)

        waitUntil("the session back") { awg.starts.get() == 2 && tunnel.lastStatus() == TunnelState.CONNECTED }
        waitUntil("the hold closed") { holding.closed }
        assertEquals(listOf("tunnel_error"), tunnel.errors())
        waitUntil("the record back") { JSONObject(dependencies.record.text).optString("protocol") == "awg" }
    }

    @Test
    fun `an owner that dies before it answers stops being named and gives the session back`() {
        val tunnel = awgService()
        tunnel.switchedToXray(Holding())
        val watch = shadowOf(app).boundServiceConnections.single()

        watch.onServiceDisconnected(ComponentName(app, XrayService::class.java))
        idle()
        tunnel.network(NETWORK_TWO, capabilities(), WIFI_LINK)

        waitUntil("the session back") { awg.starts.get() == 2 && tunnel.lastStatus() == TunnelState.CONNECTED }
        assertEquals("", tunnel.statuses().last().getString(ChannelKeys.SESSION_MOVED_TO))
        assertTrue(watch in shadowOf(app).unboundServiceConnections)
    }

    @Test
    fun `the owner switched to is let go once it answers`() {
        val tunnel = awgService()
        val started = tunnel.switchedToXray(Holding())
        val watch = shadowOf(app).boundServiceConnections.single()

        tunnel.answerSwitch(started, failed = false)

        assertTrue(watch in shadowOf(app).unboundServiceConnections)
    }

    @Test
    fun `a connect from the notification of the service switched away from keeps the hold`() {
        shadowOf(app).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)
        val tunnel = awgService()
        val holding = Holding()
        val started = tunnel.switchedToXray(holding)
        assertTrue(checkNotNull(tunnel.service.postedNotificationTexts).actions.isEmpty())

        app.sendBroadcast(Intent(TunnelActions.CONNECT).setPackage(app.packageName))
        idle()

        assertFalse(holding.closed)
        assertEquals(emptyList<String>(), tunnel.errors())
        tunnel.answerSwitch(started, failed = false)
        assertTrue(holding.closed)
    }

    @Test
    fun `a stop by hand before the answer keeps the session down`() {
        val tunnel = awgService()
        val started = tunnel.switchedToXray(Holding())

        tunnel.disconnect()
        settle()
        tunnel.answerSwitch(started, failed = true)
        settle()

        assertEquals(1, awg.starts.get())
        assertEquals(TunnelState.DISCONNECTED, tunnel.state)
    }

    @Test
    fun `a switch nobody answers closes the hold at its deadline and lets the service go once the answer is overdue`() {
        val tunnel = awgService()
        val holding = Holding()
        val started = tunnel.switchedToXray(holding)
        tunnel.service.onUnbind(Intent())
        idle()

        advance(90_000L)
        assertTrue(holding.closed)
        assertFalse("the answer is still waited for", shadowOf(tunnel.service).isStoppedBySelf)
        advance(250_000L)
        assertTrue(shadowOf(tunnel.service).isStoppedBySelf)

        tunnel.answerSwitch(started, failed = true)
        assertEquals(1, awg.starts.get())
    }

    @Test
    fun `a refusal after the hold's deadline still gives the session back`() {
        val tunnel = awgService()
        val holding = Holding()
        val started = tunnel.switchedToXray(holding)
        advance(90_000L)
        assertTrue(holding.closed)

        tunnel.answerSwitch(started, failed = true)
        tunnel.network(NETWORK_TWO, capabilities(), WIFI_LINK)

        waitUntil("the session back") { awg.starts.get() == 2 && tunnel.lastStatus() == TunnelState.CONNECTED }
        assertEquals("", tunnel.statuses().last().getString(ChannelKeys.SESSION_MOVED_TO))
    }

    @Test
    fun `a session a network's rule moved names its new owner, and a stop follows it there`() {
        val tunnel = awgService()
        tunnel.switchedToXray(Holding())
        assertEquals(XrayService::class.java.name, tunnel.statuses().last().getString(ChannelKeys.SESSION_MOVED_TO))

        tunnel.disconnect()

        val stop = generateSequence { shadowOf(app).nextStartedService }.toList().single { it.action == TunnelActions.STOP }
        assertEquals(XrayService::class.java.name, stop.component?.className)
    }

    @Test
    fun `the service a network's rule moved the session from leaves the state and the notification to the new owner`() {
        val tunnel = awgService()
        val started = tunnel.switchedToXray(Holding())
        runBlocking { TunnelStateFile.write(TunnelStateDocument(state = TunnelState.CONNECTED, family = TunnelFamily.XRAY)) }

        tunnel.answerSwitch(started, failed = false)
        assertFalse(shadowOf(tunnel.service).isLastForegroundNotificationAttached)
        tunnel.destroy()
        settle(500)

        val written = runBlocking { TunnelStateFile.read() }
        assertEquals(TunnelState.CONNECTED, written.state)
        assertEquals(TunnelFamily.XRAY, written.family)
    }

    @Test
    fun `a hold nobody takes over closes after its deadline`() {
        val tunnel = awgService()
        val holding = Holding()
        tunnel.service.holdingForTest = { holding }
        tunnel.connectAndWait()

        tunnel.disconnect(switching = true)
        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
        tunnel.service.onUnbind(Intent())
        idle()
        assertFalse(holding.closed)
        assertFalse(shadowOf(tunnel.service).isStoppedBySelf)

        advance(90_000L)
        assertTrue(holding.closed)
        assertTrue(shadowOf(tunnel.service).isStoppedBySelf)
    }

    @Test
    fun `an owner that does not start gives the hold back and raises the session again`() {
        val tunnel = awgService()
        val holding = Holding()
        tunnel.service.holdingForTest = { holding }
        tunnel.service.startOwner = { _, _ -> false }
        val config = rulesConfig(JSONObject().put("protocol", "xray").put("sessionServerId", "x"))
        tunnel.onCellular(config)

        tunnel.judged(NETWORK_TWO, capabilities(), WIFI_LINK)
        tunnel.network(NETWORK_TWO, capabilities(), WIFI_LINK)

        waitUntil("the session back") { awg.starts.get() == 2 && tunnel.lastStatus() == TunnelState.CONNECTED }
        waitUntil("the hold closed") { holding.closed }
        assertEquals(listOf("tunnel_error"), tunnel.errors())
        waitUntil("the record back") { dependencies.record.text == config }
    }

    @Test
    fun `the raise clock checks the link, raises again, then gives up with an error first`() {
        val tunnel = awgService()
        val holding = Holding()
        tunnel.service.holdingForTest = { holding }
        awg.announces = false
        tunnel.connect()
        tunnel.network(NETWORK_ONE)
        waitUntil("the first attempt") { awg.starts.get() == 1 }

        advance(120_000L)
        settle(20)
        assertEquals(false, shadowOf(manager).reportedNetworkConnectivity[NETWORK_ONE])
        assertEquals(0, awg.stops.get())
        advance(15_000L)
        settle(20)
        advance(15_000L)
        waitUntil("raised again") { awg.starts.get() == 2 || awg.stops.get() == 1 }
        tunnel.network(NETWORK_ONE)
        waitUntil("the second attempt") { awg.starts.get() == 2 }
        assertFalse("the hold stands until the next session decides", holding.closed)

        var steps = 0
        while (tunnel.errors().isEmpty() && steps++ < 20) {
            advance(15_000L)
            settle(20)
        }
        waitUntil(
            "given up",
            state = {
                "status ${tunnel.lastStatus()}, errors ${tunnel.errors()}, starts ${awg.starts.get()}, " +
                    "stops ${awg.stops.get()}, events ${tunnel.received.map { it.event }}"
            },
        ) { tunnel.lastStatus() == TunnelState.DISCONNECTED }
        val order = tunnel.received.map { it.event to TunnelState.of(it.data) }
        val error = order.indexOfFirst { it.first == ServiceEvent.ERROR }
        val down = order.indexOfLast { it.first == ServiceEvent.STATUS_CHANGED && it.second == TunnelState.DISCONNECTED }
        assertEquals(listOf("tunnel_error"), tunnel.errors())
        assertTrue(error in 0 until down)
        assertEquals(2, awg.starts.get())
    }

    @Test
    fun `a link that fails stops the raise clock until it carries again`() {
        val tunnel = awgService()
        awg.announces = false
        tunnel.connect()
        tunnel.network(NETWORK_ONE)
        waitUntil("the first attempt") { awg.starts.get() == 1 }

        tunnel.network(NETWORK_ONE, capabilities(validated = false))
        repeat(14) { advance(15_000L) }
        settle()
        assertEquals("time stood still while the link failed", 0, awg.stops.get())

        tunnel.network(NETWORK_ONE, capabilities())
        repeat(7) { advance(15_000L) }
        settle()
        assertEquals("the whole window starts over", 0, awg.stops.get())
        repeat(3) { advance(15_000L) }
        waitUntil("raised again") { awg.stops.get() == 1 }
    }

    @Test
    fun `a network change while reconnecting starts the reconnect over`() {
        val tunnel = awgService()
        awg.restartGate.close()
        awg.restartFails = false
        awg.pathNarrower = 1280
        tunnel.connect()
        tunnel.network(NETWORK_ONE)
        waitUntil("the re-raise for the path") { awg.restartGate.entered.get() == 1 }
        awg.pathNarrower = 0

        tunnel.network(NETWORK_TWO, link = linkProperties(address = "10.0.0.5/24"))
        settle()
        awg.restartGate.open()

        waitUntil("raised again") { awg.tunnelRestarts.get() == 2 && tunnel.state == TunnelState.CONNECTED }
        assertEquals(0, awg.stops.get())
    }

    @Test
    fun `a session kept across a change of network measures the new path`() {
        val tunnel = awgService()
        awg.restartFails = false
        awg.pathNarrower = 1400
        tunnel.connectAndWait("""{"protocol":"awg","description":"Test","reconnectOnNetworkChange":false}""")
        waitUntil("sized for the first path") { awg.inputs.pathMtu == 1400 && tunnel.lastStatus() == TunnelState.CONNECTED }
        awg.pathNarrower = 1300

        tunnel.network(NETWORK_TWO, link = linkProperties(address = "10.0.0.5/24"))

        waitUntil("sized for the new path") { awg.inputs.pathMtu == 1300 && tunnel.lastStatus() == TunnelState.CONNECTED }
        assertEquals(2, awg.tunnelRestarts.get())
    }

    @Test
    fun `a new session measures its path again, whatever the last one found`() {
        val tunnel = awgService()
        awg.restartFails = false
        awg.pathNarrower = 1400
        tunnel.connectAndWait()
        waitUntil("sized for the first path") { awg.inputs.pathMtu == 1400 && tunnel.lastStatus() == TunnelState.CONNECTED }
        tunnel.disconnect()
        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
        awg.pathNarrower = 1300

        tunnel.connectAndWait(network = NETWORK_TWO)

        waitUntil("sized for the new path") { awg.inputs.pathMtu == 1300 && tunnel.lastStatus() == TunnelState.CONNECTED }
    }

    @Test
    fun `a size measured before the same network took a new gateway is not applied`() {
        val tunnel = awgService()
        awg.restartFails = false
        awg.measureGate.close()
        tunnel.connectAndWait(
            """{"protocol":"awg","description":"Test","reconnectOnNetworkChange":false}""",
            link = linkProperties(gateway = "192.168.1.1")
        )
        waitUntil("the first path measuring") { awg.measureGate.entered.get() == 1 }

        tunnel.network(NETWORK_ONE, link = linkProperties(gateway = "192.168.1.254"))
        advance(1_000L)
        awg.pathAnswers += 1280
        awg.measureGate.open()
        waitUntil("the new path measured") { awg.measureGate.entered.get() == 2 }
        settle()

        assertEquals(0, awg.tunnelRestarts.get())
        assertEquals(0, awg.inputs.pathMtu)
        assertEquals(TunnelState.CONNECTED, tunnel.state)
    }

    @Test
    fun `of moves made while a path is measured only the last is measured after it`() {
        val tunnel = awgService()
        awg.restartFails = false
        awg.measureGate.close()
        tunnel.connectAndWait(
            """{"protocol":"awg","description":"Test","reconnectOnNetworkChange":false}""",
            link = linkProperties(gateway = "192.168.1.1")
        )
        waitUntil("the first path measuring") { awg.measureGate.entered.get() == 1 }

        listOf("192.168.1.253", "192.168.1.254").forEach {
            tunnel.network(NETWORK_ONE, link = linkProperties(gateway = it))
            advance(1_000L)
        }
        awg.pathAnswers += listOf(1280, 1300)
        awg.measureGate.open()

        waitUntil("sized for the last path") { awg.inputs.pathMtu == 1300 && tunnel.lastStatus() == TunnelState.CONNECTED }
        assertEquals(2, awg.measureGate.entered.get())
        assertEquals(1, awg.tunnelRestarts.get())
    }

    @Test
    fun `a session back up without a switch reads no record`() {
        val tunnel = awgService()
        awg.restartFails = false
        tunnel.connectAndWait()
        waitUntil("the record") { dependencies.record.text == DEFAULT_CONFIG }
        val read = dependencies.record.reads.get()

        repeat(3) { round ->
            app.sendBroadcast(Intent(TunnelActions.RECONNECT).setPackage(app.packageName))
            waitUntil("raised again") { awg.tunnelRestarts.get() == round + 1 && tunnel.state == TunnelState.CONNECTED }
            idle()
        }

        assertEquals(read, dependencies.record.reads.get())
    }

    @Test
    fun `a change of network with two channels does not reconnect`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        awg.channels = 2
        awg.calls.clear()

        tunnel.network(NETWORK_TWO, link = linkProperties(address = "10.0.0.5/24"))
        waitUntil("the reach refreshed") { "refreshBypassReach" in awg.calls && "wakeAfterSleep" in awg.calls }

        assertEquals(0, awg.tunnelRestarts.get())
        assertEquals(TunnelState.CONNECTED, tunnel.state)
    }

    @Test
    fun `a change of network without reconnecting asked for does not reconnect`() {
        val tunnel = awgService()
        tunnel.connectAndWait("""{"protocol":"awg","description":"Test","reconnectOnNetworkChange":false}""")
        awg.calls.clear()

        tunnel.network(NETWORK_TWO, link = linkProperties(address = "10.0.0.5/24", mtu = 1400))
        waitUntil("the reach refreshed") { "refreshBypassReach" in awg.calls && "wakeAfterSleep" in awg.calls }

        assertEquals(0, awg.tunnelRestarts.get())
        assertEquals(TunnelState.CONNECTED, tunnel.state)
    }

    @Test
    fun `a narrower link of the same network reconnects`() {
        val tunnel = awgService()
        tunnel.connectAndWait(link = linkProperties(mtu = 1500))

        tunnel.network(NETWORK_ONE, link = linkProperties(mtu = 1400))
        advance(1_000L)

        waitUntil("reconnected") { awg.tunnelRestarts.get() == 1 }
    }

    @Test
    fun `a narrower link under a size fixed by hand keeps the session`() {
        val tunnel = awgService()
        tunnel.connectAndWait(link = linkProperties(mtu = 1500))
        awg.restoreInterface(InterfaceMemo(1280, 1280, null, sizedForLink = InterfaceMemo.BY_HAND))

        tunnel.network(NETWORK_ONE, link = linkProperties(mtu = 1400))
        advance(1_000L)
        settle()

        assertEquals(0, awg.tunnelRestarts.get())
        assertEquals(TunnelState.CONNECTED, tunnel.state)
    }

    @Test
    fun `a narrower link under a measured size measures it again`() {
        val tunnel = awgService()
        tunnel.connectAndWait(link = linkProperties(mtu = 1500))
        awg.restoreInterface(InterfaceMemo(1380, 1380, null, sizedForLink = InterfaceMemo.NOT_BY_LINK))

        tunnel.network(NETWORK_ONE, link = linkProperties(mtu = 1400))
        advance(1_000L)

        waitUntil("reconnected") { awg.tunnelRestarts.get() == 1 }
    }

    @Test
    fun `a narrower link with two channels does not reconnect`() {
        val tunnel = awgService()
        tunnel.connectAndWait(link = linkProperties(mtu = 1500))
        awg.channels = 2

        tunnel.network(NETWORK_ONE, link = linkProperties(mtu = 1400))
        advance(1_000L)
        settle()

        assertEquals(0, awg.tunnelRestarts.get())
    }

    @Test
    fun `a live change of the server a network chose keeps the way back to the base`() {
        val tunnel = awgService()
        awg.restartFails = false
        val config = rulesConfig(serverB)
        tunnel.onCellular(config)
        tunnel.network(NETWORK_TWO, capabilities(), WIFI_LINK)
        advance(NETWORK_SERVER_SETTLE_MILLIS)
        waitUntil("the server of the network") { tunnel.statuses().last().getString(ChannelKeys.SESSION_SERVER_ID) == "b" }

        val edited = JSONObject(serverB.toString())
            .put("description", "B edited")
            .put("networkServers", JSONObject(config).getJSONArray("networkServers"))
        tunnel.send(ServiceAction.RECONFIGURE, Bundle().apply {
            putInt(ChannelKeys.RECONFIGURE_REQUEST, 1)
            putString(ChannelKeys.RECONFIGURE_CONFIG, edited.toString())
        })
        waitUntil("the change") { tunnel.statuses().last().getString(ChannelKeys.SESSION_NAME) == "B edited" }

        tunnel.judgedOnceReconnected(NETWORK_THREE, CELLULAR, CELLULAR_LINK)
        waitUntil("back to the base") { tunnel.statuses().last().getString(ChannelKeys.SESSION_SERVER_ID) == "a" }
    }

    @Test
    fun `servers of networks given to a live session are judged at once`() {
        val tunnel = awgService()
        tunnel.connect("""{"protocol":"awg","description":"A","sessionServerId":"a"}""")
        tunnel.network(NETWORK_ONE, capabilities(), WIFI_LINK)
        waitUntil("connected") { tunnel.lastStatus() == TunnelState.CONNECTED }

        val entries = JSONArray().put(JSONObject().put("transport", "wifi").put("config", serverB))
        tunnel.send(ServiceAction.NETWORK_SERVERS, Bundle().apply { putString(ChannelKeys.NETWORK_SERVERS, entries.toString()) })

        waitUntil("the server of the network") { tunnel.statuses().last().getString(ChannelKeys.SESSION_SERVER_ID) == "b" }
        assertEquals(1, awg.applies.get())
    }

    @Test
    fun `servers of networks are answered by whether a session here took them`() {
        val tunnel = awgService()
        val entries = JSONArray().put(JSONObject().put("transport", "wifi").put("config", serverB)).toString()
        fun handed(number: Int): Boolean {
            tunnel.send(ServiceAction.NETWORK_SERVERS, Bundle().apply {
                putString(ChannelKeys.NETWORK_SERVERS, entries)
                putInt(ChannelKeys.NETWORK_SERVERS_REQUEST, number)
            })
            val answer = tunnel.events(ServiceEvent.NETWORK_SERVERS_TAKEN).single { it.getInt(ChannelKeys.NETWORK_SERVERS_REQUEST) == number }
            return answer.getBoolean(ChannelKeys.NETWORK_SERVERS_TAKEN)
        }

        assertFalse(handed(1))
        tunnel.connect("""{"protocol":"awg","description":"A","sessionServerId":"a"}""")
        tunnel.network(NETWORK_ONE, CELLULAR, CELLULAR_LINK)
        waitUntil("connected") { tunnel.lastStatus() == TunnelState.CONNECTED }

        assertTrue(handed(2))
    }

    @Test
    fun `sealed servers of networks are opened by name, and a name that opens nothing changes nothing`() {
        val tunnel = awgService()
        tunnel.onCellular("""{"protocol":"awg","description":"A","sessionServerId":"a"}""")
        val entries = JSONArray().put(JSONObject().put("transport", "wifi").put("config", serverB)).toString()
        fun handed(number: Int, name: String): Boolean {
            tunnel.send(ServiceAction.NETWORK_SERVERS, Bundle().apply {
                putString(ChannelKeys.CONFIG_NAME, name)
                putInt(ChannelKeys.NETWORK_SERVERS_REQUEST, number)
            })
            val answer = tunnel.events(ServiceEvent.NETWORK_SERVERS_TAKEN).single { it.getInt(ChannelKeys.NETWORK_SERVERS_REQUEST) == number }
            return answer.getBoolean(ChannelKeys.NETWORK_SERVERS_TAKEN)
        }

        assertTrue(handed(1, checkNotNull(dependencies.handoff.put(entries))))
        assertFalse(handed(2, "gone"))

        waitUntil("the record") { JSONObject(dependencies.record.text).has("networkServers") }
        assertEquals(entries, JSONObject(dependencies.record.text).getJSONArray("networkServers").toString())
    }

    @Test
    fun `taking the last server of a network away returns to the active server for good`() {
        val tunnel = awgService()
        tunnel.connect("""{"protocol":"awg","description":"A","sessionServerId":"a"}""")
        tunnel.network(NETWORK_ONE, capabilities(), WIFI_LINK)
        waitUntil("connected") { tunnel.lastStatus() == TunnelState.CONNECTED }
        val entries = JSONArray().put(JSONObject().put("transport", "wifi").put("config", serverB))
        tunnel.send(ServiceAction.NETWORK_SERVERS, Bundle().apply { putString(ChannelKeys.NETWORK_SERVERS, entries.toString()) })
        waitUntil("the server of the network") { tunnel.statuses().last().getString(ChannelKeys.SESSION_SERVER_ID) == "b" }

        tunnel.send(ServiceAction.NETWORK_SERVERS, Bundle().apply { putString(ChannelKeys.NETWORK_SERVERS, "[]") })

        waitUntil("back to the active server") { tunnel.statuses().last().getString(ChannelKeys.SESSION_SERVER_ID) == "a" }
        assertEquals(2, awg.applies.get())
        waitUntil("the record") { JSONObject(dependencies.record.text).optString("sessionServerId") == "a" }
        val last = JSONObject(dependencies.record.text)
        assertFalse("the rule taken away came back in the record", last.has("networkServers"))
        assertFalse(last.has("networkBase"))
    }

    @Test
    fun `the last server of a network taken away during the move to it brings the session back`() {
        val tunnel = awgService()
        tunnel.connect("""{"protocol":"awg","description":"A","sessionServerId":"a"}""")
        tunnel.network(NETWORK_ONE, capabilities(), WIFI_LINK)
        waitUntil("connected") { tunnel.lastStatus() == TunnelState.CONNECTED }
        awg.applyGate.close()
        val entries = JSONArray().put(JSONObject().put("transport", "wifi").put("config", serverB))
        tunnel.send(ServiceAction.NETWORK_SERVERS, Bundle().apply { putString(ChannelKeys.NETWORK_SERVERS, entries.toString()) })
        waitUntil("the engine taking the server of the network") { awg.applyGate.entered.get() == 1 }

        tunnel.send(ServiceAction.NETWORK_SERVERS, Bundle().apply { putString(ChannelKeys.NETWORK_SERVERS, "[]") })
        awg.applyGate.open()

        waitUntil("back to the active server") {
            awg.applies.get() == 2 && tunnel.statuses().last().getString(ChannelKeys.SESSION_SERVER_ID) == "a"
        }
        waitUntil("the record") { JSONObject(dependencies.record.text).optString("sessionServerId") == "a" }
        val last = JSONObject(dependencies.record.text)
        assertFalse("the rule taken away came back in the record", last.has("networkServers"))
        assertFalse(last.has("networkBase"))
    }

    @Test
    fun `rules given where the session stays are written down for the next process`() {
        val tunnel = awgService()
        tunnel.onCellular("""{"protocol":"awg","description":"A","sessionServerId":"a"}""")
        val entries = JSONArray().put(JSONObject().put("transport", "wifi").put("config", serverB))

        tunnel.send(ServiceAction.NETWORK_SERVERS, Bundle().apply { putString(ChannelKeys.NETWORK_SERVERS, entries.toString()) })

        waitUntil("the record") { JSONObject(dependencies.record.text).has("networkServers") }
        val last = JSONObject(dependencies.record.text)
        assertEquals("a", last.getString("sessionServerId"))
        assertEquals(entries.toString(), last.getJSONArray("networkServers").toString())
        assertEquals("a", last.getJSONObject("networkBase").getString("sessionServerId"))
        assertEquals(0, awg.applies.get())
    }

    @Test
    fun `servers of networks given while the record is shut keep the way back`() {
        val tunnel = awgService()
        awg.restartFails = false
        tunnel.onCellular("""{"protocol":"awg","description":"A","sessionServerId":"a"}""")
        waitUntil("the record of the session") { dependencies.record.text.contains("\"a\"") }
        dependencies.record.unreadable = true
        val entries = JSONArray().put(JSONObject().put("transport", "wifi").put("config", serverB))
        tunnel.send(ServiceAction.NETWORK_SERVERS, Bundle().apply { putString(ChannelKeys.NETWORK_SERVERS, entries.toString()) })
        assertTrue(tunnel.events(ServiceEvent.NETWORK_SERVERS_TAKEN).single().getBoolean(ChannelKeys.NETWORK_SERVERS_TAKEN))
        dependencies.record.unreadable = false

        tunnel.network(NETWORK_TWO, capabilities(), WIFI_LINK)
        advance(NETWORK_SERVER_SETTLE_MILLIS)
        waitUntil("the server of the network") { tunnel.statuses().last().getString(ChannelKeys.SESSION_SERVER_ID) == "b" }
        waitUntil("the record on it") { JSONObject(dependencies.record.text).getString("sessionServerId") == "b" }
        val base = JSONObject(dependencies.record.text).getJSONObject("networkBase")
        assertEquals("a", JSONObject(base.getString("config")).getString("sessionServerId"))

        tunnel.judgedOnceReconnected(NETWORK_THREE, CELLULAR, CELLULAR_LINK)
        waitUntil("back to the base") { tunnel.statuses().last().getString(ChannelKeys.SESSION_SERVER_ID) == "a" }
    }

    private fun trustingHome(name: String = "Test"): String = JSONObject(DEFAULT_CONFIG).put("description", name)
        .put("trustedNetworks", JSONArray().put(fingerprintEntry(wifiFingerprint(gateway = "192.168.1.1")))).toString()

    @Test
    fun `a return that failed waits for the trusted network to be left again`() {
        val tunnel = awgService()
        tunnel.returnFromTrustedFails()

        tunnel.network(NETWORK_TWO, capabilities(), WIFI_LINK)
        advance(120_000L)
        settle()
        assertEquals(2, awg.starts.get())
        assertFalse(shadowOf(tunnel.service).isStoppedBySelf)

        tunnel.network(NETWORK_THREE, CELLULAR, CELLULAR_LINK)
        waitUntil("the tunnel back") { awg.starts.get() == 3 && tunnel.state == TunnelState.CONNECTED }
    }

    /** Lowered for a portal, then on the trusted network with the portal behind. */
    private fun Harness<*>.portalLeftForHome() {
        val reachability = callbacksOf("UnderlyingReachability").single()
        reachability.portal(NETWORK_ONE)
        waitUntil("lowered for the portal") { lastStatus() == TunnelState.DISCONNECTED }
        deviceOn(capabilities(), WIFI_LINK)
        network(NETWORK_TWO, capabilities(), WIFI_LINK)
        reachability.onCapabilitiesChanged(NETWORK_TWO, capabilities())
        reachability.onBlockedStatusChanged(NETWORK_TWO, false)
        idle()
        network(NETWORK_TWO, capabilities(), WIFI_LINK)
        settle()
    }

    @Test
    fun `a portal left behind for a trusted network raises nothing there`() {
        val tunnel = awgService()
        tunnel.onCellular(trustingHome())

        tunnel.portalLeftForHome()

        assertEquals(1, awg.starts.get())
        assertTrue(tunnel.statuses().last().getBoolean(ChannelKeys.DOWN_BY_RULE))
    }

    /** The new owner of a switch, up to the engine that has not answered yet. */
    private fun switchComingUp(): Harness<XrayService> {
        xray.announces = false
        val target = xrayService()
        shadowOf(app).clearStartedServices()
        target.service.onStartCommand(
            Intent(app, XrayService::class.java)
                .putExtra(TunnelExtras.VPN_CONFIG, JSONObject(trustingHome("X")).put("protocol", "xray").toString())
                .putExtra(TunnelExtras.SWITCHED_FROM, AwgService::class.java.name)
                .putExtra(TunnelExtras.SWITCH_ATTEMPT, 7L),
            0,
            1
        )
        target.network(NETWORK_ONE, CELLULAR, CELLULAR_LINK)
        waitUntil("raising") { xray.starts.get() == 1 }
        return target
    }

    private fun Harness<*>.keepsTheSwitch() {
        waitUntil("lowered") { lastStatus() == TunnelState.DISCONNECTED }
        val answer = generateSequence { shadowOf(app).nextStartedService }.single { it.action == TunnelActions.SWITCH_ANSWERED }
        assertFalse(answer.getBooleanExtra(TunnelExtras.SWITCH_FAILED, true))
    }

    @Test
    fun `a switch lowered by the rule before it came up is not given back to the service it left`() {
        val target = switchComingUp()

        target.network(NETWORK_TWO, capabilities(), WIFI_LINK)

        target.keepsTheSwitch()
    }

    @Test
    fun `a switch paused before it came up is not given back to the service it left`() {
        val target = switchComingUp()

        target.send(ServiceAction.PAUSE, Bundle().apply { putLong(ChannelKeys.PAUSED_UNTIL, System.currentTimeMillis() + 60_000L) })

        target.keepsTheSwitch()
    }

    @Test
    fun `a switch lowered for a portal before its session was heard up is not given back to the service it left`() {
        val target = switchComingUp()

        xray.handshakeArrives()
        callbacksOf("UnderlyingReachability").single().portal(NETWORK_ONE)

        target.keepsTheSwitch()
    }

    @Test
    fun `a switch stopped by hand before it came up is not given back to the service it left`() {
        val target = switchComingUp()

        target.disconnect()

        target.keepsTheSwitch()
    }

    private fun Harness<*>.reconfigure(config: String, session: Long = 0L) = send(ServiceAction.RECONFIGURE, Bundle().apply {
        putInt(ChannelKeys.RECONFIGURE_REQUEST, 1)
        putString(ChannelKeys.RECONFIGURE_CONFIG, config)
        putLong(ChannelKeys.SESSION_ID, session)
    })

    @Test
    fun `another server taken live is measured, and what the way to the one left measured is dropped`() {
        val tunnel = awgService()
        awg.restartFails = false
        awg.measureGate.close()
        tunnel.connectAndWait()
        waitUntil("the first path measuring") { awg.measureGate.entered.get() == 1 }

        tunnel.reconfigure(serverB.toString())
        waitUntil("the server taken") { tunnel.statuses().last().getString(ChannelKeys.SESSION_SERVER_ID) == "b" }
        awg.pathAnswers += listOf(1280, 1300)
        awg.measureGate.open()

        waitUntil("sized for the new server") { awg.inputs.pathMtu == 1300 && tunnel.lastStatus() == TunnelState.CONNECTED }
        assertEquals(1, awg.tunnelRestarts.get())
    }

    @Test
    fun `a change meant for an earlier session does not reach the one up now`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        val earlier = tunnel.statuses().last().getLong(ChannelKeys.SESSION_ID)
        tunnel.disconnect()
        waitUntil("disconnected") { tunnel.lastStatus() == TunnelState.DISCONNECTED }
        tunnel.connectAndWait(serverB.toString())

        tunnel.reconfigure(DEFAULT_CONFIG, session = earlier)
        settle()

        assertFalse(tunnel.events(ServiceEvent.RECONFIGURED).single().getBoolean(ChannelKeys.RECONFIGURED))
        assertEquals(0, awg.applies.get())

        tunnel.reconfigure(serverB.toString(), session = tunnel.statuses().last().getLong(ChannelKeys.SESSION_ID))
        waitUntil("the change of this session") { awg.applies.get() == 1 }
    }
}
