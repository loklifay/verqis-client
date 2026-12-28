package io.verqis.client.flutter

import android.os.Bundle
import android.os.SystemClock
import io.verqis.client.protocol.TunnelState
import io.verqis.client.service.ChannelKeys
import io.verqis.client.service.HandedConfig
import io.verqis.client.service.MemoryHandoff
import io.verqis.client.service.ServiceAction
import io.verqis.client.service.ServiceEvent
import io.verqis.client.service.ServiceOwner
import io.verqis.client.service.TunnelExtras
import io.verqis.client.service.TunnelStateFile
import io.verqis.client.service.advance
import io.verqis.client.service.idle
import io.verqis.client.service.settle
import io.verqis.client.service.waitUntil
import io.verqis.client.util.Log
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withTimeout
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowNetwork

private fun FakeService.answer(event: ServiceEvent, action: ServiceAction, requestKey: String, fill: Bundle.() -> Unit) {
    val number = sent(action).last().getInt(requestKey)
    reply(event, Bundle().apply {
        putInt(requestKey, number)
        fill()
    })
}

@RunWith(RobolectricTestRunner::class)
internal class TunnelPluginQuestionTest : TunnelPluginTest() {

    @Test
    fun `questions without a service are answered at once`() {
        harness.attach()

        val route = harness.call { explainRoute("example.com", emptyList(), null) }
        val resolver = harness.call { probeResolver("10.8.1.1", false) }
        val check = harness.call { checkResolver("192.0.2.53", "tls") }
        val names = harness.call { recentNames() }
        val compare = harness.call { compareResolvers("a.example", "10.8.1.1") }
        val edit = harness.call { reconfigure(AWG_CONFIG) }

        assertNull(route.value)
        assertNull(resolver.value)
        assertNull(check.value)
        assertNull(names.value)
        assertNull(compare.value)
        assertFalse(edit.value.applied)
    }

    @Test
    fun `an unanswered question gives up at its deadline and a late answer is dropped`() {
        harness.attachedTo(harness.awg)
        val route = harness.call { explainRoute("example.com", listOf("192.0.2.80"), null) }
        val asked = harness.awg.sent(ServiceAction.EXPLAIN_ROUTE).single()
        assertEquals("example.com", asked.getString(ChannelKeys.ROUTE_NAME))
        assertEquals(listOf("192.0.2.80"), asked.getStringArrayList(ChannelKeys.ROUTE_ADDRESSES))

        advance(ROUTE_DEADLINE_MILLIS - 1)
        assertFalse(route.done)
        advance(1)
        assertNull(route.value)

        advance(1_000)
        harness.awg.answer(ServiceEvent.ROUTE_EXPLAINED, ServiceAction.EXPLAIN_ROUTE, ChannelKeys.ROUTE_REQUEST) {
            putString(ChannelKeys.ROUTE_ANSWER, """{"route":"tunnel"}""")
        }
        assertNull(route.value)
    }

    @Test
    fun `answers come back by number`() {
        harness.attachedTo(harness.awg)

        val route = harness.call { explainRoute("example.com", emptyList(), null) }
        harness.awg.answer(ServiceEvent.ROUTE_EXPLAINED, ServiceAction.EXPLAIN_ROUTE, ChannelKeys.ROUTE_REQUEST) {
            putString(ChannelKeys.ROUTE_ANSWER, """{"route":"tunnel"}""")
        }
        val resolver = harness.call { probeResolver("10.8.1.1", false) }
        harness.awg.answer(ServiceEvent.RESOLVER_PROBED, ServiceAction.PROBE_RESOLVER, ChannelKeys.RESOLVER_REQUEST) {
            putBoolean(ChannelKeys.RESOLVER_ANSWERED, true)
        }
        val unable = harness.call { probeResolver("10.8.1.1", true) }
        harness.awg.answer(ServiceEvent.RESOLVER_PROBED, ServiceAction.PROBE_RESOLVER, ChannelKeys.RESOLVER_REQUEST) {}
        val check = harness.call { checkResolver("192.0.2.53", "https") }
        val checked = harness.awg.sent(ServiceAction.CHECK_RESOLVER).single()
        harness.awg.answer(ServiceEvent.RESOLVER_CHECKED, ServiceAction.CHECK_RESOLVER, ChannelKeys.RESOLVER_CHECK_REQUEST) {
            putString(ChannelKeys.RESOLVER_VERDICT, "{}")
        }
        val names = harness.call { recentNames() }
        harness.awg.answer(ServiceEvent.NAMES_READ, ServiceAction.RECENT_NAMES, ChannelKeys.NAMES_REQUEST) {
            putStringArrayList(ChannelKeys.NAMES, arrayListOf("example.com"))
        }
        val compare = harness.call { compareResolvers("a.example", "10.8.1.1") }
        harness.awg.answer(ServiceEvent.RESOLVERS_COMPARED, ServiceAction.COMPARE_RESOLVERS, ChannelKeys.COMPARE_REQUEST) {
            putString(ChannelKeys.COMPARE_ANSWER, "{}")
        }

        assertEquals("""{"route":"tunnel"}""", route.value)
        assertEquals(true, resolver.value)
        assertNull("the engine cannot ask", unable.value)
        assertEquals("{}", check.value)
        assertEquals("192.0.2.53", checked.getString(ChannelKeys.RESOLVER_CHECK_ADDRESS))
        assertEquals("https", checked.getString(ChannelKeys.RESOLVER_CHECK_TRANSPORT))
        assertEquals(
            listOf(false, true),
            harness.awg.sent(ServiceAction.PROBE_RESOLVER).map { it.getBoolean(ChannelKeys.RESOLVER_DATAGRAM) },
        )
        assertEquals(listOf("example.com"), names.value)
        assertEquals("{}", compare.value)
        val asked = harness.awg.sent(ServiceAction.COMPARE_RESOLVERS).single()
        assertEquals("a.example", asked.getString(ChannelKeys.COMPARE_NAME))
        assertEquals("10.8.1.1", asked.getString(ChannelKeys.COMPARE_RESOLVER))
    }

    @Test
    fun `an answer with an error fails the route question with its text`() {
        harness.attachedTo(harness.awg)

        val route = harness.call { explainRoute("example.com", emptyList(), null) }
        harness.awg.answer(ServiceEvent.ROUTE_EXPLAINED, ServiceAction.EXPLAIN_ROUTE, ChannelKeys.ROUTE_REQUEST) {
            putString(ChannelKeys.ERROR, "No session")
        }

        assertEquals("tunnel_error", route.errorCode)
        assertEquals("No session", route.errorMessage)
    }

    @Test
    fun `a service going away answers every question in flight at once`() {
        harness.attachedTo(harness.awg)
        val names = harness.call { recentNames() }
        val compare = harness.call { compareResolvers("a.example", "10.8.1.1") }

        harness.system.kill(ServiceOwner.AWG)

        assertNull(names.value)
        assertNull(compare.value)
    }

    @Test
    fun `an XRay probe around the tunnel asks the session under a deadline of its batches`() {
        harness.attachedTo(harness.xray)
        val documents = listOf("{}", "{}", "{}")

        val answered = harness.call { probeXray(documents, 4_000, 3, true, null, 1) }
        val asked = harness.xray.sent(ServiceAction.PROBE_XRAY).single()
        assertEquals(documents, asked.getStringArrayList(ChannelKeys.PROBE_DOCUMENTS))
        assertEquals(4_000, asked.getInt(ChannelKeys.PROBE_TIMEOUT))
        assertEquals(3, asked.getInt(ChannelKeys.PROBE_AT_ONCE))
        harness.xray.answer(ServiceEvent.XRAY_PROBED, ServiceAction.PROBE_XRAY, ChannelKeys.PROBE_REQUEST) {
            putString(ChannelKeys.PROBE_ANSWERS, "[1,2,3]")
        }
        assertEquals("[1,2,3]", answered.value)

        val unanswered = harness.call { probeXray(documents, 4_000, 3, true, null, 1) }
        advance(11_999)
        assertFalse(unanswered.done)
        advance(1)
        assertEquals("tunnel_error", unanswered.errorCode)
    }

    @Test
    fun `an XRay probe nobody waits for any longer is cancelled in the session`() {
        harness.attachedTo(harness.xray)

        val answered = harness.call { probeXray(listOf("{}"), 1_000, 1, true, null, 1) }
        harness.xray.answer(ServiceEvent.XRAY_PROBED, ServiceAction.PROBE_XRAY, ChannelKeys.PROBE_REQUEST) {
            putString(ChannelKeys.PROBE_ANSWERS, "[]")
        }
        assertEquals("[]", answered.value)
        val unanswered = harness.call { probeXray(listOf("{}"), 1_000, 1, true, null, 1) }
        val number = harness.xray.sent(ServiceAction.PROBE_XRAY).last().getInt(ChannelKeys.PROBE_REQUEST)
        advance(1_000 + SESSION_PROBE_MARGIN_MILLIS)

        assertEquals("tunnel_error", unanswered.errorCode)
        assertEquals(listOf(number), harness.xray.sent(ServiceAction.CANCEL_XRAY_PROBE).map { it.getInt(ChannelKeys.PROBE_REQUEST) })
    }

    @Test
    fun `the caller cancels its own XRay batch in the session and no other`() {
        harness.attachedTo(harness.xray)

        val cancelled = harness.call { probeXray(listOf("{}"), 4_000, 1, true, null, 6) }
        val kept = harness.call { probeXray(listOf("{}"), 4_000, 1, true, null, 7) }
        val (sixth, _) = harness.xray.sent(ServiceAction.PROBE_XRAY).map { it.getInt(ChannelKeys.PROBE_REQUEST) }
        harness.call { cancelXrayProbe(6) }
        harness.call { cancelXrayProbe(8) }
        advance(1)

        assertEquals(listOf(sixth), harness.xray.sent(ServiceAction.CANCEL_XRAY_PROBE).map { it.getInt(ChannelKeys.PROBE_REQUEST) })
        assertFalse(cancelled.done)
        assertFalse(kept.done)
    }

    @Test
    fun `an XRay probe counts at least one per batch and asks nothing for no documents`() {
        harness.attachedTo(harness.xray)

        val none = harness.call { probeXray(emptyList(), 4_000, 0, true, null, 1) }
        assertEquals("[]", none.value)
        assertTrue(harness.xray.sent(ServiceAction.PROBE_XRAY).isEmpty())

        val one = harness.call { probeXray(listOf("{}", "{}"), 1_000, 0, true, null, 1) }
        advance(2 * 1_000 + SESSION_PROBE_MARGIN_MILLIS - 1)
        assertFalse(one.done)
        advance(1)
        assertEquals("tunnel_error", one.errorCode)
    }

    @Test
    fun `an XRay probe of a batch wider than the cores raised apart waits their waves`() {
        harness.attachedTo(harness.xray)

        val wide = harness.call { probeXray(List(16) { "{}" }, 1_000, 16, true, null, 1) }
        advance(2 * 1_000 + SESSION_PROBE_MARGIN_MILLIS - 1)
        assertFalse(wide.done)
        advance(1)

        assertEquals("tunnel_error", wide.errorCode)
    }

    @Test
    fun `an XRay probe without a session fails`() {
        harness.attach()

        assertEquals("tunnel_error", harness.call { probeXray(listOf("{}"), 1_000, 1, true, null, 1) }.errorCode)
    }

    @Test
    fun `an XRay probe past the tunnel leaves the session's service alone`() {
        harness.attach()

        val probe = harness.call { probeXray(listOf("{}"), 1_000, 1, false, null, 1) }

        assertTrue(harness.starts.isEmpty())
        harness.services.values.forEach { assertTrue(it.received.isEmpty()) }
        harness.detach()
        assertEquals("the probe client is closed with the channel", "service_unavailable", probe.errorCode)
    }

    @Test
    fun `an edit names the sealed config and drops it once answered`() {
        val handoff = MemoryHandoff()
        harness.plugin.handoff = { handoff }
        harness.attachedTo(harness.xray)
        harness.xray.reply(ServiceEvent.STATUS, TunnelState.CONNECTED.status())
        val config = """{"protocol":"ssxray","description":"Test"}"""

        val taken = harness.call { reconfigure(config) }
        val asked = harness.xray.sent(ServiceAction.RECONFIGURE).single()
        assertNull(asked.getString(ChannelKeys.RECONFIGURE_CONFIG))
        assertEquals(config, handoff.read(checkNotNull(asked.getString(ChannelKeys.CONFIG_NAME))))
        harness.xray.answer(ServiceEvent.RECONFIGURED, ServiceAction.RECONFIGURE, ChannelKeys.RECONFIGURE_REQUEST) {
            putBoolean(ChannelKeys.RECONFIGURED, true)
        }

        assertTrue(taken.value.applied)
        assertTrue(handoff.configs.isEmpty())
    }

    @Test
    fun `an edit within the same process is a question`() {
        harness.attachedTo(harness.xray)
        harness.xray.reply(ServiceEvent.STATUS, TunnelState.CONNECTED.status())
        val config = """{"protocol":"ssxray","description":"Test"}"""

        val taken = harness.call { reconfigure(config) }
        assertEquals(config, harness.xray.sent(ServiceAction.RECONFIGURE).single().getString(ChannelKeys.RECONFIGURE_CONFIG))
        harness.xray.answer(ServiceEvent.RECONFIGURED, ServiceAction.RECONFIGURE, ChannelKeys.RECONFIGURE_REQUEST) {
            putBoolean(ChannelKeys.RECONFIGURED, true)
        }
        assertTrue(taken.value.applied)

        val silent = harness.call { reconfigure(config) }
        advance(RECONFIGURE_DEADLINE_MILLIS - 1)
        assertFalse(silent.done)
        advance(1)
        assertFalse(silent.value.applied)
        assertTrue(harness.starts.isEmpty())
    }

    @Test
    fun `servers of networks count as taken only when the session's owner says so`() {
        harness.attachedTo(harness.awg)

        val taken = harness.call { setNetworkServers("[]") }
        assertEquals("[]", harness.awg.sent(ServiceAction.NETWORK_SERVERS).single().getString(ChannelKeys.NETWORK_SERVERS))
        harness.awg.answer(ServiceEvent.NETWORK_SERVERS_TAKEN, ServiceAction.NETWORK_SERVERS, ChannelKeys.NETWORK_SERVERS_REQUEST) {
            putBoolean(ChannelKeys.NETWORK_SERVERS_TAKEN, true)
        }
        assertTrue(taken.value)

        val refused = harness.call { setNetworkServers("[]") }
        harness.awg.answer(ServiceEvent.NETWORK_SERVERS_TAKEN, ServiceAction.NETWORK_SERVERS, ChannelKeys.NETWORK_SERVERS_REQUEST) {
            putBoolean(ChannelKeys.NETWORK_SERVERS_TAKEN, false)
        }
        assertFalse(refused.value)

        val silent = harness.call { setNetworkServers("[]") }
        advance(NETWORK_SERVERS_DEADLINE_MILLIS)
        assertFalse(silent.value)
    }

    @Test
    fun `servers of networks of any length go sealed, and nothing is left of them once answered`() {
        val handoff = MemoryHandoff()
        harness.plugin.handoff = { handoff }
        harness.attachedTo(harness.awg)
        val entries = """[{"transport":"wifi","config":{"description":"${"x".repeat(HandedConfig.INLINE_BYTES)}"}}]"""

        val taken = harness.call { setNetworkServers(entries) }
        val asked = harness.awg.sent(ServiceAction.NETWORK_SERVERS).single()
        assertNull(asked.getString(ChannelKeys.NETWORK_SERVERS))
        assertEquals(entries, handoff.read(checkNotNull(asked.getString(ChannelKeys.CONFIG_NAME))))
        harness.awg.answer(ServiceEvent.NETWORK_SERVERS_TAKEN, ServiceAction.NETWORK_SERVERS, ChannelKeys.NETWORK_SERVERS_REQUEST) {
            putBoolean(ChannelKeys.NETWORK_SERVERS_TAKEN, true)
        }

        assertTrue(taken.value)
        assertTrue(handoff.configs.isEmpty())
    }

    @Test
    fun `servers of networks too long to go inline are refused when nothing seals them`() {
        val handoff = MemoryHandoff().apply { refuses = true }
        harness.plugin.handoff = { handoff }
        harness.attachedTo(harness.awg)

        val refused = harness.call { setNetworkServers("""["${"x".repeat(HandedConfig.INLINE_BYTES)}"]""") }

        assertEquals("request_too_large", refused.errorCode)
        assertTrue(harness.awg.sent(ServiceAction.NETWORK_SERVERS).isEmpty())
    }

    @Test
    fun `an edit without a family is refused without asking`() {
        harness.attachedTo(harness.awg)

        assertFalse(harness.call { reconfigure("""{"description":"x"}""") }.value.applied)
        assertTrue(harness.awg.sent(ServiceAction.RECONFIGURE).isEmpty())
    }

    @Test
    fun `the server's addresses fail naming only the exception class`() {
        harness.attach()

        val resolved = harness.call { resolveServer("vpn.example", listOf("https://dns.example/dns-query")) }
        waitUntil("the lookup") { resolved.done }

        assertEquals("tunnel_error", resolved.errorCode)
        val message = checkNotNull(resolved.errorMessage)
        assertFalse(message.contains("vpn.example"))
        assertTrue(message.matches(Regex("[A-Za-z]+")))
    }

    @Test
    fun `saving logs is applied here and told to the service`() {
        harness.attachedTo(harness.awg)
        try {
            val until = System.currentTimeMillis() + 60_000L
            harness.plugin.setSaveLogs(true, until, 1_048_576L)
            idle()

            assertTrue(harness.plugin.isSavingLogs())
            val sent = harness.awg.sent(ServiceAction.SET_SAVE_LOGS).single()
            assertTrue(sent.getBoolean(ChannelKeys.SAVE_LOGS))
            assertEquals(until, sent.getLong(ChannelKeys.SAVE_LOGS_UNTIL))
            assertEquals(1_048_576L, sent.getLong(ChannelKeys.SAVE_LOGS_LIMIT))
        } finally {
            Log.setSaving(false, 0L, 0L)
        }
    }

    @Test
    fun `the last choice of saving logs made before a running service connected reaches it`() {
        harness.system.running[ServiceOwner.AWG] = harness.awg
        harness.attach(connect = false)
        try {
            harness.plugin.setSaveLogs(true, System.currentTimeMillis() + 60_000L, 0L)
            harness.plugin.setSaveLogs(false, 0L, 0L)
            idle()

            val sent = harness.awg.sent(ServiceAction.SET_SAVE_LOGS).last()
            assertFalse(sent.getBoolean(ChannelKeys.SAVE_LOGS))
            assertEquals(0L, sent.getLong(ChannelKeys.SAVE_LOGS_UNTIL))
        } finally {
            Log.setSaving(false, 0L, 0L)
        }
    }

    @Test
    fun `diagnostics name the backing service and the session's age`() {
        harness.attachedTo(harness.awg)
        harness.awg.reply(ServiceEvent.STATUS, TunnelState.CONNECTED.status(0))
        advance(60_000)

        val attached = harness.call { diagnostics() }
        waitUntil("the question") { harness.awg.sent(ServiceAction.RECENT_SESSIONS).isNotEmpty() }
        harness.awg.answer(ServiceEvent.SESSIONS_READ, ServiceAction.RECENT_SESSIONS, ChannelKeys.SESSIONS_REQUEST) {
            putString(ChannelKeys.SESSIONS, """[{"serverId":"s1","end":"stopped"}]""")
        }
        waitUntil("the snapshot") { attached.done }
        val snapshot = JSONObject(attached.value)
        assertEquals("AwgService", snapshot.getJSONObject("service").getString("backing"))
        assertEquals(60_000L, snapshot.getJSONObject("tunnel").getLong("sessionMillis"))
        assertEquals("s1", snapshot.getJSONArray("sessions").getJSONObject(0).getString("serverId"))

        harness.system.running.clear()
        harness.system.kill(ServiceOwner.AWG)
        val alone = harness.call { diagnostics() }
        waitUntil("the snapshot") { alone.done }
        assertTrue(JSONObject(alone.value).getJSONObject("service").isNull("backing"))
        assertFalse("no engine process keeps them", JSONObject(alone.value).has("sessions"))
    }

    @Test
    fun `diagnostics name the network under the tunnel the status names, not the active one`() {
        val connectivity = harness.app.connectivity()
        shadowOf(connectivity).setNetworkCapabilities(checkNotNull(connectivity.activeNetwork), capabilities(validated = true))
        harness.attach()
        harness.listen()
        val underlying = ShadowNetwork.newInstance(41)
        shadowOf(connectivity).networkCallbacks.toList().forEach {
            it.onCapabilitiesChanged(underlying, capabilities(validated = false, portal = true))
            it.onBlockedStatusChanged(underlying, false)
        }
        idle()
        assertEquals("portal", harness.lastStatus()["network"])

        val asked = harness.call { diagnostics() }
        waitUntil("the snapshot") { asked.done }

        assertEquals("portal", JSONObject(asked.value).getJSONObject("network").getString("connectivity"))
    }

    @Test
    fun `diagnostics without the state file leave its fields unknown and gather the rest`() {
        harness.attachedTo(harness.awg)
        harness.awg.reply(ServiceEvent.STATUS, TunnelState.CONNECTED.status(0))
        harness.plugin.readTunnelState = { throw IOException("The store is unreadable") }

        val asked = harness.call { diagnostics() }
        waitUntil("the question") { harness.awg.sent(ServiceAction.RECENT_SESSIONS).isNotEmpty() }
        harness.awg.answer(ServiceEvent.SESSIONS_READ, ServiceAction.RECENT_SESSIONS, ChannelKeys.SESSIONS_REQUEST) {
            putString(ChannelKeys.SESSIONS, """[{"serverId":"s1","end":"stopped"}]""")
        }
        waitUntil("the snapshot") { asked.done }

        val snapshot = JSONObject(asked.value)
        assertEquals("connected", snapshot.getJSONObject("service").getString("state"))
        assertEquals("unknown", snapshot.getJSONObject("tunnel").getString("protocol"))
        assertTrue(snapshot.has("network"))
        assertEquals("s1", snapshot.getJSONArray("sessions").getJSONObject(0).getString("serverId"))
    }

    @Test
    fun `the system release is the version name`() {
        assertEquals(android.os.Build.VERSION.RELEASE, harness.plugin.systemRelease())
    }

    @Test
    @Config(sdk = [32, 36])
    fun `a system before 36_1 has no Live Updates`() {
        assertFalse(harness.plugin.liveUpdatesSupported())
    }

    @Test
    fun `from 36_1 on the system has Live Updates`() {
        assertTrue(harness.plugin.liveUpdatesSupported())
    }
}

@RunWith(RobolectricTestRunner::class)
internal class TunnelPluginHandOverTest : TunnelPluginTest() {

    private var statusAt = 0L

    /** AmneziaWG attached and up for 30 seconds, as of two seconds ago. */
    private fun awgUp() {
        advance(60_000)
        harness.attachedTo(harness.awg)
        harness.listen()
        harness.awg.reply(ServiceEvent.STATUS, TunnelState.CONNECTED.status(30_000) { putLong(ChannelKeys.SESSION_ID, 77L) })
        statusAt = SystemClock.elapsedRealtime()
        advance(2_000)
    }

    @Test
    fun `a session handed over keeps the old one on screen until the new one is up`() {
        awgUp()
        val before = harness.events().size

        val handed = harness.call { reconfigure(XRAY_CONFIG) }

        assertEquals(ServiceAction.UNREGISTER_CLIENT, harness.awg.actions().last())
        assertTrue(harness.awg.sent(ServiceAction.DISCONNECT).isEmpty())
        val (owner, intent) = harness.starts.single()
        assertEquals(ServiceOwner.XRAY, owner)
        assertEquals(XRAY_CONFIG, intent.getStringExtra(TunnelExtras.VPN_CONFIG))
        assertEquals(ServiceOwner.AWG.className, intent.getStringExtra(TunnelExtras.HAND_OVER_FROM))
        assertEquals(77L, intent.getLongExtra(TunnelExtras.HAND_OVER_SESSION, 0L))
        assertEquals(statusAt - 30_000, intent.getLongExtra(TunnelExtras.CONNECTED_SINCE, 0L))

        harness.xray.reply(ServiceEvent.STATUS, TunnelState.CONNECTING.status())
        assertEquals(before, harness.events().size)
        harness.xray.reply(ServiceEvent.STATUS_CHANGED, TunnelState.CONNECTED.status(30_100))

        assertTrue(handed.value.applied)
        assertEquals("connected", harness.lastStatus()["state"])
        assertEquals(30_100L, harness.lastStatus()["connectedForMillis"])
    }

    @Test
    fun `a failed hand-over is not heard and goes back to whoever holds the session`() {
        awgUp()
        val before = harness.events().size

        val handed = harness.call { reconfigure(XRAY_CONFIG) }
        harness.xray.error("handshake_timeout")

        assertFalse(handed.value.applied)
        assertEquals(before, harness.events().size)
        harness.system.running.remove(ServiceOwner.XRAY)
        assertTrue(harness.awg.actions().count { it == ServiceAction.REGISTER_CLIENT } >= 2)
        harness.awg.reply(ServiceEvent.STATUS, TunnelState.CONNECTED.status(32_000))
        assertEquals("connected", harness.lastStatus()["state"])
    }

    @Test
    fun `a new session that comes down fails the hand-over quietly`() {
        awgUp()
        val before = harness.events().size

        val handed = harness.call { reconfigure(XRAY_CONFIG) }
        harness.xray.reply(ServiceEvent.STATUS_CHANGED, TunnelState.DISCONNECTED.status())

        assertFalse(handed.value.applied)
        assertEquals(before, harness.events().size)
    }

    @Test
    fun `an unanswered hand-over gives up after its deadline`() {
        awgUp()
        harness.startConnects = false

        val handed = harness.call { reconfigure(XRAY_CONFIG) }
        advance(HAND_OVER_DEADLINE_MILLIS - 1)
        assertFalse(handed.done)
        advance(1)

        assertFalse(handed.value.applied)
        val rebound = harness.system.history.takeLast(ServiceOwner.entries.size)
        assertEquals("bound again to whoever runs", ServiceOwner.entries, rebound.map { it.owner })
        assertTrue(rebound.all { it.flags == 0 })
        assertEquals(setOf(ServiceOwner.AWG), harness.system.owners())
        assertEquals(2, harness.awg.actions().count { it == ServiceAction.REGISTER_CLIENT })
        assertEquals("the unconfirmed owner is stopped", listOf(ServiceOwner.XRAY to false), harness.stops)
    }

    @Test
    fun `a hand-over the engine left before its answer stops nobody and binds nothing after its deadline`() {
        awgUp()
        val handed = harness.call { reconfigure(XRAY_CONFIG) }
        val bindings = harness.system.history.size

        harness.detach()
        advance(HAND_OVER_DEADLINE_MILLIS)

        assertFalse(handed.value.applied)
        assertTrue("the handed session is left to the services", harness.stops.isEmpty())
        assertEquals("nothing is bound for a detached channel", bindings, harness.system.history.size)
    }

    @Test
    fun `a stop during a hand-over stops both owners`() {
        awgUp()
        harness.startConnects = false
        val handed = harness.call { reconfigure(XRAY_CONFIG) }

        harness.plugin.stop(false)
        idle()

        assertFalse(handed.value.applied)
        assertEquals(setOf(ServiceOwner.AWG, ServiceOwner.XRAY), harness.stops.map { it.first }.toSet())
        assertEquals("disconnected", harness.lastStatus()["state"])
    }

    private fun heldSeal(): Pair<MemoryHandoff, HeldDispatcher> {
        val handoff = MemoryHandoff()
        val sealing = HeldDispatcher()
        harness.plugin.handoff = { handoff }
        harness.plugin.sealing = sealing
        return handoff to sealing
    }

    @Test
    fun `servers of networks sealed past a stop are not sent to the next session`() {
        harness.attachedTo(harness.awg)
        val (handoff, sealing) = heldSeal()

        val given = harness.call { setNetworkServers("[]") }
        harness.plugin.stop(false)
        sealing.release()
        idle()

        assertFalse(given.value)
        assertTrue(harness.awg.sent(ServiceAction.NETWORK_SERVERS).isEmpty())
        assertTrue(handoff.configs.isEmpty())
    }

    @Test
    fun `a stop or another session while a hand-over is sealed starts nothing`() {
        val changes = listOf<() -> Unit>(
            { harness.plugin.stop(false) },
            { harness.awg.reply(ServiceEvent.STATUS, TunnelState.DISCONNECTED.status()) },
            { harness.awg.reply(ServiceEvent.STATUS, TunnelState.CONNECTED.status { putLong(ChannelKeys.SESSION_ID, 78L) }) },
            { harness.system.kill(ServiceOwner.AWG) }
        )
        awgUp()
        changes.forEachIndexed { index, change ->
            harness.awg.reply(ServiceEvent.STATUS, TunnelState.CONNECTED.status { putLong(ChannelKeys.SESSION_ID, 77L) })
            val (handoff, sealing) = heldSeal()
            val handed = harness.call { reconfigure(XRAY_CONFIG) }

            change()
            idle()
            sealing.release()
            idle()

            assertFalse("change $index", handed.value.applied)
            assertTrue("change $index", harness.starts.isEmpty())
            assertTrue("change $index", handoff.configs.isEmpty())
        }
    }

    @Test
    fun `of two hand-overs sealed at once only the first starts a service`() {
        awgUp()
        val (handoff, sealing) = heldSeal()
        val first = harness.call { reconfigure(XRAY_CONFIG) }
        val second = harness.call { reconfigure(XRAY_CONFIG) }

        sealing.release()
        idle()
        harness.xray.reply(ServiceEvent.STATUS_CHANGED, TunnelState.CONNECTED.status())

        assertTrue(first.value.applied)
        assertFalse(second.value.applied)
        assertEquals(1, harness.starts.size)
        assertEquals(1, handoff.configs.size)
    }

    @Test
    fun `a hand-over the system will not bind stops the owner it started`() {
        awgUp()
        harness.system.refused += ServiceOwner.XRAY

        val handed = harness.call { reconfigure(XRAY_CONFIG) }

        assertFalse(handed.value.applied)
        assertEquals(listOf(ServiceOwner.XRAY to false), harness.stops)
    }

    @Test
    fun `a session a network's rule moved is followed to its new owner`() {
        awgUp()
        harness.system.running[ServiceOwner.XRAY] = harness.xray
        val before = harness.events().size

        harness.awg.status(TunnelState.DISCONNECTED) { putString(ChannelKeys.SESSION_MOVED_TO, ServiceOwner.XRAY.className) }

        assertEquals("the old owner's state is not shown", before, harness.events().size)
        assertEquals(setOf(ServiceOwner.XRAY), harness.system.owners())
        harness.xray.reply(ServiceEvent.STATUS, TunnelState.CONNECTED.status())
        assertEquals("connected", harness.lastStatus()["state"])
        harness.plugin.stop(false)
        idle()
        assertEquals(1, harness.xray.sent(ServiceAction.DISCONNECT).size)
        assertTrue(harness.awg.sent(ServiceAction.DISCONNECT).isEmpty())
    }

    @Test
    fun `diagnostics keep the sessions of the owner a session moved away from`() {
        awgUp()
        harness.system.running[ServiceOwner.XRAY] = harness.xray
        harness.awg.status(TunnelState.DISCONNECTED) { putString(ChannelKeys.SESSION_MOVED_TO, ServiceOwner.XRAY.className) }
        harness.xray.reply(ServiceEvent.STATUS, TunnelState.CONNECTED.status())

        harness.awg.reply(ServiceEvent.SESSION_CLOSED, Bundle().apply {
            putString(ChannelKeys.SESSIONS, """[{"startedMillis":1000,"serverId":"a","protocol":"awg","end":"moved"}]""")
        })
        val asked = harness.call { diagnostics() }
        waitUntil("the question") { harness.xray.sent(ServiceAction.RECENT_SESSIONS).isNotEmpty() }
        harness.xray.answer(ServiceEvent.SESSIONS_READ, ServiceAction.RECENT_SESSIONS, ChannelKeys.SESSIONS_REQUEST) {
            putString(
                ChannelKeys.SESSIONS,
                """[{"startedMillis":1000,"serverId":"a","protocol":"awg","end":"moved"},""" +
                    """{"startedMillis":2000,"serverId":"x","protocol":"xray"}]""",
            )
        }
        waitUntil("the snapshot") { asked.done }

        val sessions = JSONObject(asked.value).getJSONArray("sessions")
        assertEquals(listOf("a", "x"), (0 until sessions.length()).map { sessions.getJSONObject(it).getString("serverId") })
    }

    @Test
    fun `diagnostics keep the sessions a restarted process of the same owner no longer has`() {
        awgUp()
        harness.awg.reply(ServiceEvent.SESSION_CLOSED, Bundle().apply {
            putString(ChannelKeys.SESSIONS, """[{"startedMillis":1000,"serverId":"a","protocol":"awg","end":"dropped"}]""")
        })

        fun listed(answer: String): List<String> {
            val questions = harness.awg.sent(ServiceAction.RECENT_SESSIONS).size
            val asked = harness.call { diagnostics() }
            waitUntil("the question") { harness.awg.sent(ServiceAction.RECENT_SESSIONS).size > questions }
            harness.awg.answer(ServiceEvent.SESSIONS_READ, ServiceAction.RECENT_SESSIONS, ChannelKeys.SESSIONS_REQUEST) {
                putString(ChannelKeys.SESSIONS, answer)
            }
            waitUntil("the snapshot") { asked.done }
            val sessions = JSONObject(asked.value).getJSONArray("sessions")
            return (0 until sessions.length()).map { sessions.getJSONObject(it).getString("serverId") }
        }

        assertEquals(listOf("a", "b"), listed("""[{"startedMillis":2000,"serverId":"b","protocol":"awg"}]"""))
        assertEquals(listOf("a"), listed("[]"))
    }

    @Test
    fun `diagnostics read the history of the owner bound when asked, not when the state file was read`() {
        awgUp()
        harness.awg.reply(ServiceEvent.SESSION_CLOSED, Bundle().apply {
            putString(ChannelKeys.SESSIONS, """[{"startedMillis":1000,"serverId":"a","protocol":"awg","end":"moved"}]""")
        })
        val stateRead = CompletableDeferred<Unit>()
        harness.plugin.readTunnelState = {
            withTimeout(5_000) { stateRead.await() }
            TunnelStateFile.read()
        }
        val asked = harness.call { diagnostics() }

        harness.system.running[ServiceOwner.XRAY] = harness.xray
        harness.awg.status(TunnelState.DISCONNECTED) { putString(ChannelKeys.SESSION_MOVED_TO, ServiceOwner.XRAY.className) }
        harness.xray.reply(ServiceEvent.STATUS, TunnelState.CONNECTED.status())
        stateRead.complete(Unit)
        waitUntil("the question") { harness.xray.sent(ServiceAction.RECENT_SESSIONS).isNotEmpty() }
        harness.xray.answer(ServiceEvent.SESSIONS_READ, ServiceAction.RECENT_SESSIONS, ChannelKeys.SESSIONS_REQUEST) {
            putString(ChannelKeys.SESSIONS, """[{"startedMillis":2000,"serverId":"x","protocol":"xray"}]""")
        }
        waitUntil("the snapshot") { asked.done }

        val snapshot = JSONObject(asked.value)
        assertEquals("XrayService", snapshot.getJSONObject("service").getString("backing"))
        val sessions = snapshot.getJSONArray("sessions")
        assertEquals(listOf("a", "x"), (0 until sessions.length()).map { sessions.getJSONObject(it).getString("serverId") })
    }

    @Test
    fun `a stop before the new owner of a moved session attaches reaches both owners`() {
        awgUp()

        harness.awg.status(TunnelState.DISCONNECTED) { putString(ChannelKeys.SESSION_MOVED_TO, ServiceOwner.XRAY.className) }
        harness.plugin.stop(false)
        idle()

        assertEquals(setOf(ServiceOwner.AWG to false, ServiceOwner.XRAY to false), harness.stops.toSet())
        assertEquals("disconnected", harness.lastStatus()["state"])
        harness.system.run(harness.xray)
        harness.xray.reply(ServiceEvent.STATUS, TunnelState.DISCONNECTED.status())
        assertEquals("disconnected", harness.lastStatus()["state"])
    }

    @Test
    fun `a moved session the new owner fails to raise goes back to the old owner`() {
        awgUp()
        harness.system.running[ServiceOwner.XRAY] = harness.xray

        harness.awg.status(TunnelState.DISCONNECTED) { putString(ChannelKeys.SESSION_MOVED_TO, ServiceOwner.XRAY.className) }
        harness.xray.reply(ServiceEvent.STATUS, TunnelState.CONNECTING.status())
        val before = harness.events().size
        harness.xray.status(TunnelState.DISCONNECTED)

        assertEquals("the failed owner's state is not shown", before, harness.events().size)
        assertEquals(setOf(ServiceOwner.AWG), harness.system.owners())
        harness.awg.status(TunnelState.CONNECTED)
        assertEquals("connected", harness.lastStatus()["state"])
    }

    @Test
    fun `a stop while a moved session goes back reaches the old owner before it attaches`() {
        awgUp()
        harness.system.running[ServiceOwner.XRAY] = harness.xray
        harness.awg.status(TunnelState.DISCONNECTED) { putString(ChannelKeys.SESSION_MOVED_TO, ServiceOwner.XRAY.className) }
        harness.system.running.remove(ServiceOwner.AWG)
        harness.xray.status(TunnelState.DISCONNECTED)

        harness.plugin.stop(false)
        idle()

        assertEquals(listOf(ServiceOwner.AWG to false), harness.stops)
        assertEquals("disconnected", harness.lastStatus()["state"])
        harness.system.run(harness.awg)
        harness.awg.reply(ServiceEvent.STATUS, TunnelState.DISCONNECTED.status())
        assertEquals("disconnected", harness.lastStatus()["state"])
    }

    @Test
    fun `a moved session the new owner raised stays with it`() {
        awgUp()
        harness.system.running[ServiceOwner.XRAY] = harness.xray

        harness.awg.status(TunnelState.DISCONNECTED) { putString(ChannelKeys.SESSION_MOVED_TO, ServiceOwner.XRAY.className) }
        harness.xray.status(TunnelState.CONNECTED)
        harness.xray.status(TunnelState.DISCONNECTED)

        assertEquals("disconnected", harness.lastStatus()["state"])
        assertEquals(setOf(ServiceOwner.XRAY), harness.system.owners())
    }

    @Test
    fun `the new process dying during a hand-over is not called an engine stop`() {
        awgUp()
        val before = harness.events().size

        val handed = harness.call { reconfigure(XRAY_CONFIG) }
        harness.system.kill(ServiceOwner.XRAY)

        assertFalse(handed.value.applied)
        assertTrue(harness.events().drop(before).none { it is StreamEvent.Failure })
        assertTrue("nothing left to stop", harness.stops.isEmpty())
    }

    @Test
    fun `an edit sealed past a stop or another session is not sent`() {
        val changes = listOf<() -> Unit>(
            { harness.plugin.stop(true) },
            { harness.awg.reply(ServiceEvent.STATUS, TunnelState.CONNECTED.status { putLong(ChannelKeys.SESSION_ID, 78L) }) }
        )
        awgUp()
        changes.forEachIndexed { index, change ->
            harness.awg.reply(ServiceEvent.STATUS, TunnelState.CONNECTED.status { putLong(ChannelKeys.SESSION_ID, 77L) })
            val (handoff, sealing) = heldSeal()
            val edited = harness.call { reconfigure(AWG_CONFIG) }

            change()
            idle()
            sealing.release()
            idle()

            assertFalse("change $index", edited.value.applied)
            assertTrue("change $index", harness.awg.sent(ServiceAction.RECONFIGURE).isEmpty())
            assertTrue("change $index", handoff.configs.isEmpty())
        }
    }

    @Test
    fun `two edits reach the session named and in the order they were made, the first sealed slower`() {
        awgUp()
        val handoff = MemoryHandoff()
        harness.plugin.handoff = { handoff }
        harness.plugin.sealing = Dispatchers.IO
        handoff.sealGate.close()
        harness.call { reconfigure(AWG_CONFIG) }
        waitUntil("the first sealing") { handoff.sealGate.entered.get() == 1 }
        val later = MemoryHandoff()
        harness.plugin.handoff = { later }
        harness.call { reconfigure("""{"protocol":"awg","description":"Later"}""") }
        settle()

        handoff.sealGate.open()
        waitUntil("both edits") { harness.awg.sent(ServiceAction.RECONFIGURE).size == 2 }

        val sent = harness.awg.sent(ServiceAction.RECONFIGURE)
        assertEquals(listOf(true, false), sent.map { it.getString(ChannelKeys.CONFIG_NAME) in handoff.configs.keys })
        assertEquals(listOf(77L, 77L), sent.map { it.getLong(ChannelKeys.SESSION_ID) })
    }

    @Test
    fun `a session closed by a restarted process joins the ones closed before it, each once`() {
        awgUp()
        val a = """{"startedMillis":1000,"serverId":"a","protocol":"awg","end":"dropped"}"""
        val b = """{"startedMillis":2000,"serverId":"b","protocol":"awg","end":"stopped"}"""
        for (closed in listOf("[$a]", "[$b]", "[$b]")) {
            harness.awg.reply(ServiceEvent.SESSION_CLOSED, Bundle().apply { putString(ChannelKeys.SESSIONS, closed) })
        }

        val asked = harness.call { diagnostics() }
        waitUntil("the question") { harness.awg.sent(ServiceAction.RECENT_SESSIONS).isNotEmpty() }
        harness.awg.answer(ServiceEvent.SESSIONS_READ, ServiceAction.RECENT_SESSIONS, ChannelKeys.SESSIONS_REQUEST) {
            putString(ChannelKeys.SESSIONS, "[$b]")
        }
        waitUntil("the snapshot") { asked.done }

        val sessions = JSONObject(asked.value).getJSONArray("sessions")
        assertEquals(listOf("a", "b"), (0 until sessions.length()).map { sessions.getJSONObject(it).getString("serverId") })
    }
}
