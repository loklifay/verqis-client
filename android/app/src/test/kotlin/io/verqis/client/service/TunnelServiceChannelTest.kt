package io.verqis.client.service

import android.os.Bundle
import android.os.DeadObjectException
import android.os.Handler
import android.os.IBinder
import android.os.IInterface
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.Parcel
import io.verqis.client.protocol.TunnelState
import io.verqis.client.protocol.TunnelStatistics
import java.io.FileDescriptor
import java.net.ServerSocket
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** A client whose process died: every transaction fails as the binder driver would fail it. */
private class DeadBinder : IBinder {
    val transactions = AtomicInteger()

    override fun getInterfaceDescriptor(): String = "dead"
    override fun pingBinder(): Boolean = false
    override fun isBinderAlive(): Boolean = false
    override fun queryLocalInterface(descriptor: String): IInterface? = null
    override fun dump(fd: FileDescriptor, args: Array<out String>?) {}
    override fun dumpAsync(fd: FileDescriptor, args: Array<out String>?) {}

    override fun transact(code: Int, data: Parcel, reply: Parcel?, flags: Int): Boolean {
        transactions.incrementAndGet()
        throw DeadObjectException()
    }

    override fun linkToDeath(recipient: IBinder.DeathRecipient, flags: Int) {}
    override fun unlinkToDeath(recipient: IBinder.DeathRecipient, flags: Int): Boolean = false
}

/** A client alive until [die], which tells the recipients linked to it as the binder driver would. */
private class MortalBinder : IBinder {
    private val recipients = CopyOnWriteArrayList<IBinder.DeathRecipient>()

    override fun getInterfaceDescriptor(): String = "mortal"
    override fun pingBinder(): Boolean = true
    override fun isBinderAlive(): Boolean = true
    override fun queryLocalInterface(descriptor: String): IInterface? = null
    override fun dump(fd: FileDescriptor, args: Array<out String>?) {}
    override fun dumpAsync(fd: FileDescriptor, args: Array<out String>?) {}
    override fun transact(code: Int, data: Parcel, reply: Parcel?, flags: Int): Boolean = true

    override fun linkToDeath(recipient: IBinder.DeathRecipient, flags: Int) {
        recipients += recipient
    }

    override fun unlinkToDeath(recipient: IBinder.DeathRecipient, flags: Int): Boolean = recipients.remove(recipient)

    fun die() = recipients.forEach { it.binderDied() }
}

@RunWith(RobolectricTestRunner::class)
internal class TunnelServiceChannelTest : ServiceTest() {

    private class Listener {
        val received = CopyOnWriteArrayList<Received>()
        val messenger = Messenger(Handler(Looper.getMainLooper()) { message ->
            received += Received(message.what, Bundle(message.data))
            true
        })

        fun events(event: ServiceEvent) = received.filter { it.event == event }.map { it.data }
    }

    private fun Harness<*>.register(name: String, messenger: Messenger) =
        send(ServiceAction.REGISTER_CLIENT, Bundle().apply { putString(ChannelKeys.CLIENT_NAME, name) }, messenger)

    private fun Harness<*>.askAll() {
        send(ServiceAction.EXPLAIN_ROUTE, Bundle().apply {
            putInt(ChannelKeys.ROUTE_REQUEST, 1)
            putString(ChannelKeys.ROUTE_NAME, "example.com")
            putStringArrayList(ChannelKeys.ROUTE_ADDRESSES, arrayListOf("192.0.2.80"))
        })
        send(ServiceAction.PROBE_RESOLVER, Bundle().apply {
            putInt(ChannelKeys.RESOLVER_REQUEST, 2)
            putString(ChannelKeys.RESOLVER_ADDRESS, "10.8.1.1")
        })
        send(ServiceAction.CHECK_RESOLVER, Bundle().apply {
            putInt(ChannelKeys.RESOLVER_CHECK_REQUEST, 7)
            putString(ChannelKeys.RESOLVER_CHECK_ADDRESS, "192.0.2.53")
            putString(ChannelKeys.RESOLVER_CHECK_TRANSPORT, "tls")
        })
        send(ServiceAction.RECENT_NAMES, Bundle().apply { putInt(ChannelKeys.NAMES_REQUEST, 3) })
        send(ServiceAction.COMPARE_RESOLVERS, Bundle().apply {
            putInt(ChannelKeys.COMPARE_REQUEST, 4)
            putString(ChannelKeys.COMPARE_NAME, "example.com")
            putString(ChannelKeys.COMPARE_RESOLVER, "10.8.1.1")
        })
        send(ServiceAction.RECONFIGURE, Bundle().apply {
            putInt(ChannelKeys.RECONFIGURE_REQUEST, 5)
            putString(ChannelKeys.RECONFIGURE_CONFIG, DEFAULT_CONFIG)
        })
        send(ServiceAction.PROBE_XRAY, Bundle().apply {
            putInt(ChannelKeys.PROBE_REQUEST, 6)
            putStringArrayList(ChannelKeys.PROBE_DOCUMENTS, arrayListOf("{}"))
            putInt(ChannelKeys.PROBE_TIMEOUT, 1000)
            putInt(ChannelKeys.PROBE_AT_ONCE, 1)
        })
    }

    @Test
    fun `questions without a session are answered with nothing`() {
        val tunnel = awgService()

        tunnel.askAll()
        settle()

        val route = tunnel.events(ServiceEvent.ROUTE_EXPLAINED).single()
        assertEquals(1, route.getInt(ChannelKeys.ROUTE_REQUEST))
        assertFalse(route.containsKey(ChannelKeys.ROUTE_ANSWER))
        assertFalse(route.containsKey(ChannelKeys.ERROR))
        assertFalse(tunnel.events(ServiceEvent.RESOLVER_PROBED).single().containsKey(ChannelKeys.RESOLVER_ANSWERED))
        assertFalse(tunnel.events(ServiceEvent.RESOLVER_CHECKED).single().containsKey(ChannelKeys.RESOLVER_VERDICT))
        assertFalse(tunnel.events(ServiceEvent.NAMES_READ).single().containsKey(ChannelKeys.NAMES))
        assertFalse(tunnel.events(ServiceEvent.RESOLVERS_COMPARED).single().containsKey(ChannelKeys.COMPARE_ANSWER))
        assertFalse(tunnel.events(ServiceEvent.RECONFIGURED).single().getBoolean(ChannelKeys.RECONFIGURED))
        val probe = tunnel.events(ServiceEvent.XRAY_PROBED).single()
        assertEquals(6, probe.getInt(ChannelKeys.PROBE_REQUEST))
        assertEquals("IllegalStateException", probe.getString(ChannelKeys.ERROR))
    }

    @Test
    fun `questions of a live session carry their numbers back`() {
        val tunnel = awgService()
        tunnel.connectAndWait()

        tunnel.askAll()
        waitUntil("every answer") { tunnel.events(ServiceEvent.RECONFIGURED).isNotEmpty() && tunnel.events(ServiceEvent.RESOLVERS_COMPARED).isNotEmpty() }
        waitUntil("the rest") { tunnel.events(ServiceEvent.ROUTE_EXPLAINED).isNotEmpty() && tunnel.events(ServiceEvent.NAMES_READ).isNotEmpty() && tunnel.events(ServiceEvent.RESOLVER_PROBED).isNotEmpty() && tunnel.events(ServiceEvent.RESOLVER_CHECKED).isNotEmpty() }

        assertEquals("""{"route":"tunnel"}""", tunnel.events(ServiceEvent.ROUTE_EXPLAINED).single().getString(ChannelKeys.ROUTE_ANSWER))
        assertTrue(tunnel.events(ServiceEvent.RESOLVER_PROBED).single().getBoolean(ChannelKeys.RESOLVER_ANSWERED))
        assertEquals("""{"stage":"tls"}""", tunnel.events(ServiceEvent.RESOLVER_CHECKED).single().getString(ChannelKeys.RESOLVER_VERDICT))
        assertEquals(listOf("example.com"), tunnel.events(ServiceEvent.NAMES_READ).single().getStringArrayList(ChannelKeys.NAMES))
        assertEquals(5, tunnel.events(ServiceEvent.RECONFIGURED).single().getInt(ChannelKeys.RECONFIGURE_REQUEST))
        assertEquals("not an XRay session", "IllegalStateException", tunnel.events(ServiceEvent.XRAY_PROBED).single().getString(ChannelKeys.ERROR))
    }

    @Test
    fun `a question from an unregistered client is answered to it`() {
        val tunnel = awgService()
        val stranger = Listener()

        tunnel.send(ServiceAction.EXPLAIN_ROUTE, Bundle().apply {
            putInt(ChannelKeys.ROUTE_REQUEST, 7)
            putString(ChannelKeys.ROUTE_NAME, "example.com")
            putStringArrayList(ChannelKeys.ROUTE_ADDRESSES, arrayListOf())
        }, stranger.messenger)
        tunnel.send(ServiceAction.REQUEST_STATUS, replyTo = stranger.messenger)
        idle()

        assertEquals(7, stranger.events(ServiceEvent.ROUTE_EXPLAINED).single().getInt(ChannelKeys.ROUTE_REQUEST))
        assertEquals(1, stranger.events(ServiceEvent.STATUS).size)
        assertTrue(tunnel.events(ServiceEvent.ROUTE_EXPLAINED).isEmpty())
    }

    @Test
    fun `a status asked again reads always-on and lockdown anew`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        tunnel.service.alwaysOnForTest = true
        tunnel.service.lockdownForTest = false

        tunnel.send(ServiceAction.REQUEST_STATUS)

        val status = tunnel.events(ServiceEvent.STATUS).last()
        assertTrue(status.getBoolean(ChannelKeys.ALWAYS_ON))
        assertTrue(status.containsKey(ChannelKeys.LOCKDOWN))
        assertFalse(status.getBoolean(ChannelKeys.LOCKDOWN))
    }

    private fun guardInFile() = runBlocking { TunnelStateFile.read() }.let { it.alwaysOn to it.lockdown }

    @Test
    fun `a status asked again brings the state file along, once for each change of always-on and lockdown`() {
        val tunnel = awgService()
        tunnel.service.alwaysOnForTest = false
        tunnel.service.lockdownForTest = false
        tunnel.connectAndWait()
        waitUntil("the connected session in the file") { runBlocking { TunnelStateFile.read() }.state == TunnelState.CONNECTED }
        assertEquals(false to false, guardInFile())
        settle()
        val writes = dependencies.stateWrites.get()

        tunnel.service.alwaysOnForTest = true
        repeat(3) { tunnel.send(ServiceAction.REQUEST_STATUS) }

        waitUntil("the new pair in the file") { guardInFile() == true to false }
        settle()
        assertEquals(writes + 1, dependencies.stateWrites.get())
        assertEquals(TunnelState.CONNECTED, runBlocking { TunnelStateFile.read() }.state)
    }

    @Test
    fun `a status asked of a service that raised nothing leaves the state file as it was`() {
        runBlocking { TunnelStateFile.write(TunnelStateDocument(serverName = "Earlier", family = TunnelFamily.AWG)) }
        val writes = dependencies.stateWrites.get()
        val tunnel = awgService()
        tunnel.service.alwaysOnForTest = true

        tunnel.send(ServiceAction.REQUEST_STATUS)
        settle()

        assertEquals(writes, dependencies.stateWrites.get())
    }

    @Test
    fun `resolvers are compared through the tunnel and past it at once`() {
        val tunnel = awgService()
        tunnel.connectAndWait(link = linkProperties(resolvers = listOf("192.0.2.1", "192.0.2.2")))
        awg.throughTunnel = """{"answers":["198.51.100.7"]}"""

        tunnel.send(ServiceAction.COMPARE_RESOLVERS, Bundle().apply {
            putInt(ChannelKeys.COMPARE_REQUEST, 9)
            putString(ChannelKeys.COMPARE_NAME, "example.com")
            putString(ChannelKeys.COMPARE_RESOLVER, "10.8.1.1")
        })
        waitUntil("the comparison") { tunnel.events(ServiceEvent.RESOLVERS_COMPARED).isNotEmpty() }

        assertTrue("the tunnel answered before the network was asked", awg.askedPastTunnelBeforeAnswer)
        assertEquals("192.0.2.1", dependencies.pastTunnelResolver)
        val answer = JSONObject(checkNotNull(tunnel.events(ServiceEvent.RESOLVERS_COMPARED).single().getString(ChannelKeys.COMPARE_ANSWER)))
        assertEquals("198.51.100.7", answer.getJSONObject("tunnel").getJSONArray("answers").getString(0))
        assertEquals("192.0.2.80", answer.getJSONObject("network").getJSONArray("answers").getString(0))
    }

    private fun Harness<*>.probeXray(request: Int, replyTo: Messenger? = client) =
        send(ServiceAction.PROBE_XRAY, XrayProbeRequest(listOf("{}"), 1_000, 1, "").putInto(Bundle()).apply {
            putInt(ChannelKeys.PROBE_REQUEST, request)
        }, replyTo)

    private fun Harness<*>.cancelXrayProbe(request: Int, replyTo: Messenger? = client) =
        send(ServiceAction.CANCEL_XRAY_PROBE, Bundle().apply { putInt(ChannelKeys.PROBE_REQUEST, request) }, replyTo)

    @Test
    fun `a stop cancels the session's probes and what they find after it is not given`() {
        val tunnel = xrayService()
        tunnel.connectAndWait("""{"protocol":"xray","description":"X"}""")
        tunnel.probeXray(6)
        val probe = dependencies.probes.single()

        tunnel.disconnect()
        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
        assertTrue(probe.cancelled)
        probe.finish("""[{"answered":false}]""")
        waitUntil("the answer") { tunnel.events(ServiceEvent.XRAY_PROBED).isNotEmpty() }

        val answer = tunnel.events(ServiceEvent.XRAY_PROBED).single()
        assertEquals(6, answer.getInt(ChannelKeys.PROBE_REQUEST))
        assertEquals("Cancelled", answer.getString(ChannelKeys.ERROR))
        assertFalse(answer.containsKey(ChannelKeys.PROBE_ANSWERS))
        waitUntil("the probe closed") { probe.closed }
    }

    @Test
    fun `the asker cancels its own probe by number and no other`() {
        val tunnel = xrayService()
        val stranger = Listener()
        tunnel.connectAndWait("""{"protocol":"xray","description":"X"}""")
        tunnel.probeXray(6)
        tunnel.probeXray(7)
        val (sixth, seventh) = dependencies.probes

        tunnel.cancelXrayProbe(6)
        tunnel.cancelXrayProbe(7, stranger.messenger)
        tunnel.cancelXrayProbe(8)
        sixth.finish("[]")
        seventh.finish("""[{"answered":true,"roundTrip":40}]""")
        waitUntil("both answers") { tunnel.events(ServiceEvent.XRAY_PROBED).size == 2 }

        assertTrue(sixth.cancelled)
        assertFalse(seventh.cancelled)
        val answers = tunnel.events(ServiceEvent.XRAY_PROBED).associateBy { it.getInt(ChannelKeys.PROBE_REQUEST) }
        assertEquals("Cancelled", answers.getValue(6).getString(ChannelKeys.ERROR))
        assertEquals("""[{"answered":true,"roundTrip":40}]""", answers.getValue(7).getString(ChannelKeys.PROBE_ANSWERS))
        assertFalse(answers.getValue(7).containsKey(ChannelKeys.ERROR))
        waitUntil("the probes closed") { sixth.closed && seventh.closed }

        tunnel.disconnect()
        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
        assertFalse("an answered probe is forgotten, not cancelled by the stop", seventh.cancelled)
    }

    @Test
    fun `a look at the server goes to the same probe with its doors`() {
        val tunnel = xrayService()
        tunnel.connectAndWait("""{"protocol":"xray","description":"X"}""")
        val asked = XrayProbeRequest(emptyList(), 1_000, 1, "", doors = listOf("203.0.113.20:443"))

        tunnel.send(ServiceAction.PROBE_XRAY, asked.putInto(Bundle()).apply { putInt(ChannelKeys.PROBE_REQUEST, 9) })
        val probe = dependencies.probes.single()
        probe.finish("""{"doors":["open"]}""")
        waitUntil("the answer") { tunnel.events(ServiceEvent.XRAY_PROBED).isNotEmpty() }

        assertEquals(listOf("203.0.113.20:443") to "", probe.reached)
        val answer = tunnel.events(ServiceEvent.XRAY_PROBED).single()
        assertEquals("""{"doors":["open"]}""", answer.getString(ChannelKeys.PROBE_ANSWERS))
    }

    @Test
    fun `a client that leaves takes its probes with it`() {
        val tunnel = xrayService()
        tunnel.connectAndWait("""{"protocol":"xray","description":"X"}""")
        tunnel.probeXray(6)
        val probe = dependencies.probes.single()

        tunnel.send(ServiceAction.UNREGISTER_CLIENT)
        probe.finish("[]")

        assertTrue(probe.cancelled)
        waitUntil("the probe closed") { probe.closed }
    }

    @Test
    fun `a client that dies takes its probes with it while another stays bound`() {
        val tunnel = xrayService()
        tunnel.connectAndWait("""{"protocol":"xray","description":"X"}""")
        val window = MortalBinder()
        val messenger = Messenger(window)
        tunnel.register("Window", messenger)
        tunnel.probeXray(6, replyTo = messenger)
        val probe = dependencies.probes.single()

        window.die()

        assertTrue(probe.cancelled)
        probe.finish("[]")
        waitUntil("the probe closed") { probe.closed }
        assertEquals(TunnelState.CONNECTED, tunnel.state)
    }

    @Test
    fun `an XRay probe request reads back as it was asked`() {
        for (request in listOf(
            XrayProbeRequest(listOf("{}", """{"a":1}"""), 4_000, 3, ""),
            XrayProbeRequest(listOf("{}"), 2_000, 1, "example.com"),
            XrayProbeRequest(emptyList(), 5_000, 1, "", doors = listOf("203.0.113.20:443"))
        )) {
            assertEquals(request, XrayProbeRequest.of(request.putInto(Bundle())))
        }
    }

    @Test
    fun `a dead client leaves the broadcast list`() {
        val tunnel = awgService()
        val dead = DeadBinder()
        tunnel.register("Dead", Messenger(dead))

        tunnel.connectAndWait()
        assertEquals(1, dead.transactions.get())
        tunnel.disconnect()
        waitUntil("disconnected") { tunnel.lastStatus() == TunnelState.DISCONNECTED }

        assertEquals(1, dead.transactions.get())
    }

    @Test
    fun `an unknown action is skipped`() {
        val tunnel = awgService()

        checkNotNull(tunnel.channel).send(Message.obtain(null, 99))
        idle()
        tunnel.connectAndWait()

        assertEquals(TunnelState.CONNECTED, tunnel.state)
    }

    @Test
    fun `registering the same messenger again replaces it`() {
        val tunnel = awgService()
        tunnel.register(ChannelKeys.SCREEN_CLIENT, tunnel.client)

        tunnel.connectAndWait()

        assertEquals(1, tunnel.statuses().count { TunnelState.of(it) == TunnelState.CONNECTED })
    }

    @Test
    fun `a guest let in is in the status without credentials, and out of it once revoked`() {
        val tunnel = awgService()
        awg.proxy = "0.0.0.0:1080"
        awg.proxyGuests = emptyList()
        val port = ServerSocket(0).use { it.localPort }
        tunnel.connectAndWait("""{"protocol":"awg","description":"Server","proxy":{"mode":"share","port":$port}}""")
        val before = System.currentTimeMillis()

        tunnel.send(ServiceAction.ADMIT_PROXY_GUEST, Bundle().apply {
            putInt(ChannelKeys.PROXY_GUEST_REQUEST, 4)
            putString(ChannelKeys.PROXY_GUEST_ID, "1")
            putString(ChannelKeys.PROXY_GUEST_USER, "anna")
            putString(ChannelKeys.PROXY_GUEST_PASSWORD, "guest-password")
            putLong(ChannelKeys.PROXY_GUEST_MILLIS, 3_600_000L)
            putBoolean(ChannelKeys.PROXY_GUEST_LOCAL_NETWORK, true)
        })
        waitUntil("the answer") { tunnel.events(ServiceEvent.PROXY_GUEST_ADMITTED).isNotEmpty() }

        val answer = tunnel.events(ServiceEvent.PROXY_GUEST_ADMITTED).single()
        assertEquals(4, answer.getInt(ChannelKeys.PROXY_GUEST_REQUEST))
        assertTrue(answer.getBoolean(ChannelKeys.PROXY_GUEST_TAKEN))
        val status = tunnel.statuses().last()
        assertEquals(listOf("1"), status.getStringArray(ChannelKeys.PROXY_GUEST_IDS)?.toList())
        assertEquals(listOf(true), status.getBooleanArray(ChannelKeys.PROXY_GUEST_LOCAL)?.toList())
        assertTrue(checkNotNull(status.getLongArray(ChannelKeys.PROXY_GUEST_ENDS)).single() >= before + 3_600_000L)
        assertFalse(status.keySet().any { "guest-password" in status.getString(it).orEmpty() })

        tunnel.send(ServiceAction.REVOKE_PROXY_GUEST, Bundle().apply { putString(ChannelKeys.PROXY_GUEST_ID, "1") })
        waitUntil("the end") { tunnel.events(ServiceEvent.PROXY_GUEST_REVOKED).isNotEmpty() }

        assertEquals(emptyList<String>(), tunnel.statuses().last().getStringArray(ChannelKeys.PROXY_GUEST_IDS)?.toList())
    }

    @Test
    fun `the status names the whole session`() {
        val tunnel = awgService()
        awg.proxy = "0.0.0.0:1080"
        val port = ServerSocket(0).use { it.localPort }
        tunnel.connectAndWait(
            """{"protocol":"awg","description":"Server","sessionServerId":"s1","sessionConfigDigest":"5f1d0c3e",""" +
                """"proxy":{"mode":"share","port":$port}}"""
        )
        advance(90_000L)

        tunnel.send(ServiceAction.REQUEST_STATUS)
        val status = tunnel.events(ServiceEvent.STATUS).single()

        assertEquals(TunnelState.CONNECTED.ordinal, status.getInt(TunnelState.STATUS_KEY))
        assertTrue(status.getLong(ChannelKeys.CONNECTED_FOR) >= 90_000L)
        assertEquals(0L, status.getLong(ChannelKeys.PAUSE_LEFT))
        assertEquals("0.0.0.0:1080", status.getString(ChannelKeys.PROXY_LISTENING))
        assertEquals(2, status.getInt(ChannelKeys.PROXY_CLIENTS))
        assertEquals("s1", status.getString(ChannelKeys.SESSION_SERVER_ID))
        assertEquals("Server", status.getString(ChannelKeys.SESSION_NAME))
        assertEquals("5f1d0c3e", status.getString(ChannelKeys.CONFIG_DIGEST))
        listOf(
            ChannelKeys.ALWAYS_ON, ChannelKeys.DOWN_BY_RULE, ChannelKeys.DOWN_FOR_PORTAL,
            ChannelKeys.STOP_ASKED, ChannelKeys.UNANSWERED, ChannelKeys.STARVED, ChannelKeys.LOCAL_NETWORKS_BEHIND,
            ChannelKeys.APPS_BEHIND
        ).forEach { key ->
            assertTrue("$key is missing", status.containsKey(key))
            assertFalse(status.getBoolean(key))
        }
    }

    @Test
    fun `a status after a stop by hand is disconnected, asked and empty`() {
        val tunnel = awgService()
        tunnel.connectAndWait("""{"protocol":"awg","description":"Server","sessionServerId":"s1","sessionConfigDigest":"d"}""")

        tunnel.disconnect()
        waitUntil("disconnected") { tunnel.lastStatus() == TunnelState.DISCONNECTED }

        val status = tunnel.statuses().last()
        assertTrue(status.getBoolean(ChannelKeys.STOP_ASKED))
        assertEquals("", status.getString(ChannelKeys.SESSION_SERVER_ID))
        assertEquals("", status.getString(ChannelKeys.SESSION_NAME))
        assertEquals("", status.getString(ChannelKeys.CONFIG_DIGEST))
        assertEquals(-1, status.getInt(ChannelKeys.PROXY_CLIENTS))
        assertEquals(0L, status.getLong(ChannelKeys.CONNECTED_FOR))
    }

    @Test
    fun `statistics go once a second only while the screen asks`() {
        val tunnel = awgService()
        val other = Listener()
        tunnel.register("Other", other.messenger)
        tunnel.connectAndWait()
        advance(3_000L)
        settle()
        assertTrue(other.events(ServiceEvent.STATISTICS).isEmpty())

        tunnel.send(ServiceAction.SEND_STATISTICS, Bundle().apply { putBoolean(ChannelKeys.SEND_STATISTICS, true) })
        waitUntil("the first sample") { other.events(ServiceEvent.STATISTICS).size == 1 }
        advance(1_000L)
        waitUntil("the second sample") { other.events(ServiceEvent.STATISTICS).size == 2 }
        assertTrue(other.events(ServiceEvent.STATISTICS).last().containsKey("secondChannelHeldMillis"))

        tunnel.send(ServiceAction.UNREGISTER_CLIENT)
        settle()
        val heard = other.events(ServiceEvent.STATISTICS).size
        advance(3_000L)
        settle()
        assertEquals(heard, other.events(ServiceEvent.STATISTICS).size)
    }

    @Test
    fun `the status goes out again once the callers of the port change while a screen looks`() {
        val tunnel = awgService()
        awg.proxy = "0.0.0.0:1080"
        val port = ServerSocket(0).use { it.localPort }
        tunnel.connectAndWait("""{"protocol":"awg","description":"Server","proxy":{"mode":"share","port":$port}}""")
        val connected = tunnel.statuses().size
        awg.callers = 3
        advance(3_000L)
        settle()
        assertEquals("a status nobody looks at", connected, tunnel.statuses().size)

        tunnel.send(ServiceAction.SEND_STATISTICS, Bundle().apply { putBoolean(ChannelKeys.SEND_STATISTICS, true) })
        waitUntil("the callers") { tunnel.statuses().last().getInt(ChannelKeys.PROXY_CLIENTS) == 3 }
        advance(1_000L)
        waitUntil("the next sample") { tunnel.events(ServiceEvent.STATISTICS).size == 2 }
        settle()
        assertEquals("the same number told again", connected + 1, tunnel.statuses().size)

        awg.callers = 0
        advance(1_000L)
        waitUntil("the callers gone") { tunnel.statuses().last().getInt(ChannelKeys.PROXY_CLIENTS) == 0 }
    }

    @Test
    fun `each sample carries when it was read`() {
        val tunnel = awgService()
        awg.sample = TunnelStatistics(rxBytes = 1)
        tunnel.connectAndWait()

        tunnel.send(ServiceAction.SEND_STATISTICS, Bundle().apply { putBoolean(ChannelKeys.SEND_STATISTICS, true) })
        waitUntil("the first sample") { tunnel.events(ServiceEvent.STATISTICS).size == 1 }
        advance(1_000L)
        waitUntil("the second sample") { tunnel.events(ServiceEvent.STATISTICS).size == 2 }

        val (first, second) = tunnel.events(ServiceEvent.STATISTICS).map { it.getLong("sampledAtMillis") }
        assertTrue("the first sample was read at $first", first > 0)
        assertEquals(1_000L, second - first)
    }

    @Test
    fun `a screen found dead ends only its own statistics`() {
        val tunnel = awgService()
        val gone = Messenger(DeadBinder())
        tunnel.register(ChannelKeys.SCREEN_CLIENT, gone)
        val wanted = Bundle().apply { putBoolean(ChannelKeys.SEND_STATISTICS, true) }
        tunnel.send(ServiceAction.SEND_STATISTICS, wanted, gone)
        tunnel.send(ServiceAction.SEND_STATISTICS, wanted)

        tunnel.connectAndWait()

        waitUntil("the first sample") { tunnel.events(ServiceEvent.STATISTICS).isNotEmpty() }
        advance(1_000L)
        waitUntil("the second sample") { tunnel.events(ServiceEvent.STATISTICS).size == 2 }
    }

    @Test
    fun `statistics stop while the session reconnects`() {
        val tunnel = awgService()
        tunnel.connectAndWait(link = linkProperties(mtu = 1500))
        tunnel.send(ServiceAction.SEND_STATISTICS, Bundle().apply { putBoolean(ChannelKeys.SEND_STATISTICS, true) })
        waitUntil("the first sample") { tunnel.events(ServiceEvent.STATISTICS).isNotEmpty() }
        awg.restartGate.close()

        tunnel.network(NETWORK_ONE, link = linkProperties(mtu = 1400))
        advance(1_000L)
        waitUntil("reconnecting") { tunnel.state == TunnelState.RECONNECTING && tunnel.lastStatus() == TunnelState.RECONNECTING }
        val heard = tunnel.events(ServiceEvent.STATISTICS).size
        advance(3_000L)
        settle()

        assertEquals(heard, tunnel.events(ServiceEvent.STATISTICS).size)
        awg.restartGate.open()
    }
}
