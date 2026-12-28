package io.verqis.client.service

import android.content.Intent
import android.os.Bundle
import io.verqis.client.XrayService
import io.verqis.client.protocol.LiveAnswer
import io.verqis.client.protocol.RaiseException
import io.verqis.client.protocol.TunnelState
import io.verqis.client.protocol.TunnelStatistics
import java.util.concurrent.atomic.AtomicLong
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

private const val PROVEN_MILLIS = 180_000L

/** The one way out of a silent way in that a session takes with no window there. */
@RunWith(RobolectricTestRunner::class)
internal class TunnelServiceSpareTest : ServiceTest() {

    private fun way(container: String, protocol: String = "awg"): JSONObject =
        JSONObject().put("protocol", protocol).put("description", container).put("sessionServerId", "a")
            .put("sessionContainer", container).put("sessionVariant", "a|$container|")

    private fun withSpare(spare: JSONObject = way("spare"), through: String? = null): JSONObject =
        way("main").put("spareVariant", JSONObject().put("config", spare).put("through", through))

    private fun Harness<*>.proven(config: JSONObject = withSpare()) {
        awg.restartFails = false
        connectAndWait(config.toString())
        advance(PROVEN_MILLIS)
        settle()
    }

    private fun Harness<*>.variant(): String? = statuses().last().getString(ChannelKeys.SESSION_VARIANT)

    private fun Harness<*>.everUnanswered(): Boolean = statuses().any { it.getBoolean(ChannelKeys.UNANSWERED) }

    private fun recordCarriesSpare(): Boolean = JSONObject(dependencies.record.text).has("spareVariant")

    private fun FakeEngine.silentServer() {
        val sent = AtomicLong()
        sampler = { TunnelStatistics(rxBytes = 1_000L, txBytes = sent.addAndGet(64 * 1024L), lastHandshakeSeconds = 10L) }
    }

    @Test
    fun `a way silent after its reconnect is left for the spare one, and only the spare one's silence is told`() {
        val tunnel = awgService()
        tunnel.proven()
        awg.silentServer()

        stepUntil("the spare way") { tunnel.variant() == "a|spare|" }

        assertEquals(listOf("spare"), awg.appliedConfigs.map { it.getString("sessionContainer") })
        assertEquals("the session never went down", 1, awg.starts.get())
        assertFalse(tunnel.everUnanswered())
        waitUntil("the record") { !recordCarriesSpare() }

        stepUntil("unanswered") { tunnel.everUnanswered() }
        assertEquals("one change a connection", 1, awg.applies.get())
    }

    @Test
    fun `a reconnect nobody answers moves to the spare way before the engine gives up`() {
        val tunnel = awgService()
        tunnel.proven()
        awg.restartAnnounces = false

        app.sendBroadcast(Intent(TunnelActions.RECONNECT).setPackage(app.packageName))
        waitUntil("reconnecting") { tunnel.state == TunnelState.RECONNECTING }
        advance(40_000L)
        settle()
        assertEquals(1, awg.starts.get())
        stepUntil("the spare way") { awg.startNames.lastOrNull() == "spare" }

        waitUntil("connected") { tunnel.lastStatus() == TunnelState.CONNECTED }
        assertEquals("a|spare|", tunnel.variant())
        assertFalse(recordCarriesSpare())
    }

    @Test
    fun `a spare way of the other family is handed to its process`() {
        val tunnel = awgService()
        tunnel.proven(withSpare(way("amnezia-xray", "xray")))
        shadowOf(app).clearStartedServices()
        awg.silentServer()

        stepUntil("the session lowered") { tunnel.state == TunnelState.DISCONNECTED }

        val handed = JSONObject(dependencies.handoff.configs.values.single())
        assertEquals("amnezia-xray", handed.getString("sessionContainer"))
        assertFalse(handed.has("spareVariant"))
        val started = generateSequence { shadowOf(app).nextStartedService }.map { it.component?.className }.toList()
        assertTrue(XrayService::class.java.name in started)
        assertFalse("a failed switch comes back without it", JSONObject(dependencies.record.document.accepted.text).has("spareVariant"))
    }

    @Test
    fun `a spare way that does not come up gives the session back to the one it left`() {
        val tunnel = awgService()
        tunnel.proven()
        awg.applyAnswer = LiveAnswer.UNKNOWN
        awg.silentServer()
        awg.startFailure = RaiseException("The name was not found")
        awg.startRefused = "spare"

        stepUntil("back") { awg.startNames.toList() == listOf("main", "spare", "main") }

        waitUntil("connected") { tunnel.lastStatus() == TunnelState.CONNECTED }
        assertEquals("a|main|", tunnel.variant())
        assertFalse(recordCarriesSpare())
    }

    @Test
    fun `a spare way nobody answers on gives the session back before the engine gives up`() {
        val tunnel = awgService()
        tunnel.proven()
        awg.applyAnswer = LiveAnswer.UNKNOWN
        awg.announces = false
        awg.silentServer()
        stepUntil("the spare way tried") { awg.startNames.lastOrNull() == "spare" }
        awg.sampler = null

        stepUntil("back") { awg.startNames.toList() == listOf("main", "spare", "main") }
        awg.handshakeArrives()

        waitUntil("connected") { tunnel.lastStatus() == TunnelState.CONNECTED }
        assertEquals("a|main|", tunnel.variant())
        advance(120_000L)
        settle()
        assertEquals("no way is tried again by itself", 3, awg.starts.get())
    }

    @Test
    fun `a stop while the spare way comes up leaves the tunnel down`() {
        val tunnel = awgService()
        tunnel.proven()
        awg.applyAnswer = LiveAnswer.UNKNOWN
        awg.announces = false
        awg.silentServer()
        stepUntil("the spare way tried") { awg.startNames.lastOrNull() == "spare" }

        tunnel.disconnect()
        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
        advance(60_000L)
        settle()

        assertEquals(TunnelState.DISCONNECTED, tunnel.state)
        assertEquals(2, awg.starts.get())
    }

    @Test
    fun `a network that carries nothing leaves the spare way for later`() {
        val tunnel = awgService()
        tunnel.proven()
        tunnel.service.underlay.deliver(NETWORK_ONE, capabilities(validated = false), linkProperties())
        idle()
        awg.silentServer()

        advance(120_000L)
        settle()

        assertEquals(0, awg.applies.get())
        assertEquals("a|main|", tunnel.variant())
        assertTrue(recordCarriesSpare())
    }

    @Test
    fun `a way that has not worked yet is the window's to leave`() {
        val tunnel = awgService()
        awg.restartFails = false
        tunnel.connectAndWait(withSpare().toString())
        awg.silentServer()

        stepUntil("unanswered") { tunnel.everUnanswered() }

        assertEquals(0, awg.applies.get())
    }

    @Test
    fun `a pause calls the spare way off`() {
        val tunnel = awgService()
        tunnel.proven()

        app.sendBroadcast(
            Intent(TunnelActions.PAUSE).setPackage(app.packageName)
                .putExtra(TunnelExtras.PAUSED_UNTIL, System.currentTimeMillis() + 600_000L)
        )

        waitUntil("paused") { tunnel.state == TunnelState.DISCONNECTED }
        waitUntil("the record") { !recordCarriesSpare() }
    }

    @Test
    fun `a trusted network calls the spare way off`() {
        val tunnel = awgService()
        val home = JSONObject().put("transport", "wifi").put("subnet", "192.168.7.0/24").put("gateway", "192.168.7.1")
        tunnel.proven(withSpare().put("trustedNetworks", JSONArray().put(home)))

        tunnel.network(NETWORK_TWO, link = linkProperties(address = "192.168.7.10/24", gateway = "192.168.7.1"))

        waitUntil("lowered") { tunnel.state == TunnelState.DISCONNECTED }
        waitUntil("the record") { !recordCarriesSpare() }
    }

    @Test
    fun `a config changed under the session calls the spare way off`() {
        val tunnel = awgService()
        tunnel.proven()

        tunnel.send(ServiceAction.RECONFIGURE, Bundle().apply {
            putInt(ChannelKeys.RECONFIGURE_REQUEST, 1)
            putString(ChannelKeys.RECONFIGURE_CONFIG, way("main").put("mtu", 1280).toString())
        })
        waitUntil("the change taken") { tunnel.events(ServiceEvent.RECONFIGURED).isNotEmpty() }
        awg.silentServer()

        stepUntil("unanswered") { tunnel.everUnanswered() }
        assertEquals("a|main|", tunnel.variant())
        assertFalse(recordCarriesSpare())
    }

    @Test
    fun `the server a spare way enters by takes it along when it is deleted`() {
        val tunnel = awgService()
        tunnel.proven(withSpare(through = "c"))

        tunnel.send(ServiceAction.FORGET_SERVERS, Bundle().apply { putStringArrayList(ChannelKeys.SERVER_IDS, arrayListOf("c")) })

        waitUntil("the record") { !recordCarriesSpare() }
        assertEquals(TunnelState.CONNECTED, tunnel.state)
    }

    @Test
    fun `the rules of networks and the circle go on under the spare way, with it as their base`() {
        val rules = JSONArray().put(JSONObject().put("transport", "wifi").put("config", way("other")))
        val spare = checkNotNull(SpareWay.of(withSpare()))

        val own = spare.raise(rules, "a" to way("main").toString(), null)
        assertEquals("spare", JSONObject(own.getJSONObject("networkBase").getString("config")).getString("sessionContainer"))
        val moved = spare.raise(rules, "z" to way("main").toString(), null)
        assertEquals("z", moved.getJSONObject("networkBase").getString("sessionServerId"))
        assertFalse(spare.raise(null, null, null).has("networkServers"))
    }

    @Test
    fun `a container left silent is not forced again by the rule that names it`() {
        val tunnel = awgService()
        val rules = JSONArray().put(JSONObject().put("transport", "wifi").put("container", "main").put("config", way("main")))
        tunnel.proven(withSpare().put("networkServers", rules))
        awg.silentServer()

        stepUntil("the spare way") { tunnel.variant() == "a|spare|" }
        waitUntil("the record") { JSONObject(dependencies.record.text).optString("sessionContainer") == "spare" }
        val passed = JSONObject(dependencies.record.text).getJSONObject("passedWays")
        assertEquals("main", passed.getJSONArray("containers").getString(0))
        tunnel.send(ServiceAction.NETWORK_SERVERS, Bundle().apply { putString(ChannelKeys.NETWORK_SERVERS, rules.toString()) })
        settle()

        assertEquals("a|spare|", tunnel.variant())
    }

    @Test
    fun `a base keeps no spare way, and one into another server is none`() {
        assertFalse(JSONObject(networkBaseOf(withSpare())).has("spareVariant"))
        assertNull(SpareWay.of(withSpare(way("spare").put("sessionServerId", "b"))))
        assertNull(SpareWay.of(withSpare(way("spare", "ikev2"))))
    }
}
