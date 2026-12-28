package io.verqis.client.xray

import android.content.Context
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInfo
import android.net.ConnectivityManager
import android.system.OsConstants
import io.verqis.client.engines.libXray.LibXray
import io.verqis.client.protocol.CodedException
import io.verqis.client.protocol.ErrorCode
import io.verqis.client.protocol.LiveWait
import io.verqis.client.protocol.PortBusyException
import io.verqis.client.protocol.ProxyProfile
import io.verqis.client.protocol.RaiseException
import io.verqis.client.protocol.SessionException
import io.verqis.client.protocol.SessionState
import io.verqis.client.protocol.SessionStep
import io.verqis.client.protocol.TunnelState
import io.verqis.client.protocol.TunnelStatistics
import io.verqis.client.util.Subnet
import io.verqis.client.util.parseAddress
import java.io.File
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.UnknownHostException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf

private const val PRIVATE_KEY = "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8="
private const val PUBLIC_KEY = "ICEiIyQlJicoKSorLC0uLzAxMjM0NTY3ODk6Ozw9Pj8="

/** A WireGuard first hop behind the door the core dials. */
private val WIREGUARD_ENTRY = """, "clientEntry": {"protocol": "wireguard", "wireguard_config_data": {
    "client_ip": "10.9.0.2", "allowed_ips": ["0.0.0.0/0"], "hostName": "entry.example", "port": 51820,
    "client_priv_key": "$PRIVATE_KEY", "server_pub_key": "$PUBLIC_KEY"},
    "door": {"port": 10900, "user": "u", "password": "p"}}"""

/** The client's probe found the server at the second of its addresses. */
private const val ANSWERED = """, "answeringAddress": "198.51.100.2""""

private class Entry(val uapi: String, val mtu: Int, val port: Int, val addresses: String) {
    var closed = false
}

@RunWith(RobolectricTestRunner::class)
class XrayEngineTest {

    private val context: Context = RuntimeEnvironment.getApplication()
    private val state = SessionState(TunnelState.CONNECTING)
    private val errors = mutableListOf<ErrorCode>()
    private val core = FakeCore()
    private val entries = mutableListOf<Entry>()
    private var entryFails = false
    private val runtime = XrayRuntime(core, ProtectionRegistry { core }, { servers, _ ->
        if (entryFails) throw IllegalStateException("no handshake")
        val raised = servers.map { Entry(it.configuration, it.mtu, it.door?.port ?: 0, it.addresses) }.also { entries += it }
        AutoCloseable { raised.forEach { it.closed = true } }
    }) {}
    private val engine = XrayEngine(runtime)
    private val names = mutableMapOf(SERVER to listOf(parseAddress("203.0.113.10")), "entry.example" to listOf(parseAddress("198.51.100.9")))
    private val looked = mutableListOf<String>()
    private val closed = mutableListOf<Int>()
    private var nextDescriptor = 41
    private val builder = FakeBuilder { ++nextDescriptor }
    private val protect: (Int) -> Boolean = { true }

    @Before
    fun setUp() {
        engine.initialize(context, state) { errors += it.code }
        engine.addressesOf = { name ->
            looked += name
            names[name] ?: throw UnknownHostException("nothing answered")
        }
        engine.connects = { _, _, _, _ -> false }
        engine.closeDescriptor = { closed += it }
    }

    private fun start(config: JSONObject = xrayConfig()) = runBlocking { engine.startTunnel(config, builder, protect) }

    private fun configFile() = File(context.cacheDir, "config.json")

    @Test
    fun `the core runs on the interface with its document cleaned and the server's address in it`() {
        start()

        val run = core.runs.single()
        assertEquals(42, run.descriptor)
        assertEquals(1500, run.mtu)
        val inbound = run.document.getJSONArray("inbounds").getJSONObject(0)
        assertEquals("tun", inbound.getString("protocol"))
        assertEquals("socks-in", inbound.getString("tag"))
        assertEquals("none", run.document.getJSONObject("log").getString("access"))
        val server = run.document.getJSONArray("outbounds").getJSONObject(0).getJSONObject("settings")
        assertEquals("203.0.113.10", server.getString("address"))
        assertEquals(TunnelState.CONNECTED, state.value)
        assertFalse(engine.hasHandshake)
    }

    @Test
    fun `of two addresses the one that accepts a connection is written, the name staying for TLS`() {
        names[SERVER] = listOf(parseAddress("198.51.100.1"), parseAddress("198.51.100.2"))
        val dialled = mutableListOf<Pair<InetAddress, Int>>()
        engine.connects = { address, port, _, _ ->
            synchronized(dialled) { dialled += address to port }
            address == parseAddress("198.51.100.2")
        }

        start()

        val proxy = core.runs.single().document.getJSONArray("outbounds").getJSONObject(0)
        assertEquals("198.51.100.2", proxy.getJSONObject("settings").getString("address"))
        assertEquals(SERVER, proxy.getJSONObject("streamSettings").getJSONObject("tlsSettings").getString("serverName"))
        assertTrue(dialled.all { it.second == 443 })
    }

    @Test
    fun `behind a first hop the first address is written without a probe`() {
        names[SERVER] = listOf(parseAddress("198.51.100.1"), parseAddress("198.51.100.2"))
        engine.connects = { _, _, _, _ -> fail("probed"); false }

        start(xrayConfig(extra = WIREGUARD_ENTRY))

        val proxy = core.runs.single().document.getJSONArray("outbounds").getJSONObject(0)
        assertEquals("198.51.100.1", proxy.getJSONObject("settings").getString("address"))
    }

    @Test
    fun `the address that answered the client is dialled under the name, and a re-raise looks the name up`() {
        names[SERVER] = listOf(parseAddress("198.51.100.1"), parseAddress("198.51.100.2"))

        val reached = mutableListOf<SessionStep>()
        engine.inputs.reached = { reached += it }
        start(xrayConfig(extra = ANSWERED))
        assertEquals(listOf(SessionStep.RESOLVED, SessionStep.INTERFACE), reached)

        val proxy = core.runs.single().document.getJSONArray("outbounds").getJSONObject(0)
        assertEquals("198.51.100.2", serverAddress(core.runs.single()))
        assertEquals(SERVER, proxy.getJSONObject("streamSettings").getJSONObject("tlsSettings").getString("serverName"))
        assertFalse(SERVER in looked)

        engine.rebindSocket()
        assertEquals("198.51.100.1", serverAddress(core.runs.last()))
        assertTrue(SERVER in looked)
    }

    @Test
    fun `the address that answered is not guessed among a balancer's servers`() {
        names["spare.example"] = listOf(parseAddress("203.0.113.20"))

        start(xrayConfig(document("spare.example"), extra = ANSWERED))

        assertEquals("203.0.113.10", serverAddress(core.runs.single()))
    }

    @Test
    fun `a balancer's server that does not resolve in time stays a name`() {
        engine.reachBudgetMillis = 200
        names["spare.example"] = listOf(parseAddress("203.0.113.20"))
        engine.addressesOf = { name ->
            if (name == "spare.example") Thread.sleep(1_000)
            names[name] ?: throw UnknownHostException("nothing answered")
        }

        start(xrayConfig(document("spare.example")))

        val spare = core.runs.single().document.getJSONArray("outbounds").getJSONObject(1)
        assertEquals("spare.example", spare.getJSONObject("settings").getString("address"))
        assertEquals(TunnelState.CONNECTED, state.value)
    }

    @Test
    fun `a balancer's server unknown everywhere stays a name too`() {
        start(xrayConfig(document("nowhere.example")))

        val spare = core.runs.single().document.getJSONArray("outbounds").getJSONObject(1)
        assertEquals("nowhere.example", spare.getJSONObject("settings").getString("address"))
    }

    @Test
    fun `a session server that resolves nowhere is its own failure, and nothing is raised`() {
        names.remove(SERVER)

        try {
            start()
            fail("started")
        } catch (e: CodedException) {
            assertEquals(ErrorCode.SERVER_UNRESOLVED, ErrorCode.of(e))
        }
        assertEquals(0, builder.established)
        assertTrue(core.runs.isEmpty())
    }

    @Test
    fun `the document file is gone after a core that started and one that did not`() {
        start()
        assertFalse(configFile().exists())
        assertEquals(configFile().absolutePath, core.runs.single().path)

        engine.stop()
        core.runError = "bad document"
        try {
            start()
            fail("started")
        } catch (e: RaiseException) {
            assertFalse(configFile().exists())
        }
    }

    @Test
    fun `a core that did not start leaves the descriptor closed and the session down`() {
        core.runError = "bad document"

        try {
            start()
            fail("started")
        } catch (e: RaiseException) {
            assertEquals(ErrorCode.TUNNEL_ERROR, ErrorCode.of(e))
        }
        assertEquals(listOf(42), closed)
        assertSame(TunnelStatistics.EMPTY, engine.statistics())
    }

    @Test
    fun `a stop during the lookup raises nothing`() {
        val looking = CountDownLatch(1)
        val answer = CountDownLatch(1)
        engine.addressesOf = { name ->
            looking.countDown()
            answer.await(5, TimeUnit.SECONDS)
            names.getValue(name)
        }
        val starting = thread { start() }
        assertTrue(looking.await(5, TimeUnit.SECONDS))

        engine.stop()
        answer.countDown()
        starting.join(5_000)

        assertEquals(0, builder.established)
        assertTrue(core.runs.isEmpty())
        assertEquals(TunnelState.DISCONNECTED, state.value)
    }

    @Test
    fun `a second start while a session is up changes nothing`() {
        start()

        start()

        assertEquals(1, core.runs.size)
        assertEquals(1, builder.established)
    }

    @Test
    fun `the controllers are registered once for every session of the process, each calling the latest protection`() {
        val asked = mutableListOf<String>()
        repeat(3) { index ->
            runBlocking { engine.startTunnel(xrayConfig(), builder) { asked += "session $index"; true } }
            engine.stop()
        }
        runBlocking { engine.startTunnel(xrayConfig(), builder) { asked += "session 3"; true } }

        assertEquals(2, core.controllers.size)
        assertTrue(core.controllers.first().protectFd(7))
        assertEquals(listOf("session 3"), asked)
    }

    @Test
    fun `a refused registration fails the raise and is tried again`() {
        core.registrationError = "too late"
        try {
            start()
            fail("started")
        } catch (e: RaiseException) {
            assertEquals(ErrorCode.TUNNEL_ERROR, ErrorCode.of(e))
        }

        core.registrationError = ""
        start()

        assertEquals(2, core.controllers.size)
    }

    @Test
    fun `without a protection given nothing is protected`() {
        assertFalse(ProtectionRegistry { core }.protect(7))
    }

    @Test
    fun `the core's log is attached once a process, and a refusal does not fail the start`() {
        core.loggerError = "no"

        engine.initialize(context, state) { }
        start()

        assertEquals(1, core.loggers.size)
        assertEquals(5L, core.loggers.single().write("hello".toByteArray()))
    }

    @Test
    fun `a WireGuard first hop comes up before the core and goes down with it`() {
        engine.inputs.linkMtu = 1500
        start(xrayConfig(extra = WIREGUARD_ENTRY))

        val entry = entries.single()
        assertEquals(1420, entry.mtu)
        assertEquals(10900, entry.port)
        assertEquals("10.9.0.2/32", entry.addresses)
        assertFalse(entry.closed)

        engine.stop()
        assertTrue(entry.closed)
    }

    @Test
    fun `a WireGuard first hop is sized by the link and its own server, unless it names a size`() = runBlocking {
        engine.inputs.linkMtu = 1300
        start(xrayConfig(extra = WIREGUARD_ENTRY))
        assertEquals(1240, entries.last().mtu)

        names["entry.example"] = listOf(parseAddress("2001:db8::9"))
        engine.inputs.linkMtu = 1400
        engine.restartTunnel(builder, protect)
        assertEquals(1320, entries.last().mtu)

        engine.stop()
        start(xrayConfig(extra = WIREGUARD_ENTRY.replace("\"port\": 51820,", "\"port\": 51820, \"mtu\": \"1380\",")))
        assertEquals(1380, entries.last().mtu)
    }

    @Test
    fun `a first hop that does not come up fails the raise`() {
        entryFails = true

        try {
            start(xrayConfig(extra = WIREGUARD_ENTRY))
            fail("started")
        } catch (e: RaiseException) {
            assertTrue(core.runs.isEmpty())
        }
    }

    @Test
    fun `a core that does not start closes the first hop`() {
        core.runError = "bad document"

        try {
            start(xrayConfig(extra = WIREGUARD_ENTRY))
            fail("started")
        } catch (e: RaiseException) {
            assertTrue(entries.single().closed)
        }
    }

    @Test
    fun `a first hop is raised again at the address its name has now, or keeps the last one`() {
        start(xrayConfig(extra = WIREGUARD_ENTRY))
        assertTrue(entries.single().uapi.contains("endpoint=198.51.100.9:51820"))

        names["entry.example"] = listOf(parseAddress("198.51.100.20"))
        engine.rebindSocket()
        assertTrue(entries.last().uapi.contains("endpoint=198.51.100.20:51820"))

        names.remove("entry.example")
        runBlocking { engine.restartTunnel(builder, protect) }
        assertTrue(entries.last().uapi.contains("endpoint=198.51.100.20:51820"))
        assertEquals(3, entries.size)
        assertEquals(listOf(true, true, false), entries.map { it.closed })
        assertEquals(TunnelState.CONNECTED, state.value)
    }

    @Test
    fun `every server before the core is raised, the first at the whole size`() {
        engine.inputs.linkMtu = 1500
        val first = WIREGUARD_ENTRY.replace("10.9.0.2", "10.7.0.2")
        start(xrayConfig(extra = WIREGUARD_ENTRY.dropLast(1) + first + "}"))

        assertEquals(listOf("10.7.0.2/32", "10.9.0.2/32"), entries.map { it.addresses })
        assertEquals(listOf(1420, 1360), entries.map { it.mtu })
    }

    @Test
    fun `a second core before the session's own is refused`() {
        val core = """, "clientEntry": {"protocol": "xray", "xray_config_data": {"config": "{}"},
            "door": {"port": 10808, "user": "u", "password": "p"}}"""

        try {
            start(xrayConfig(extra = WIREGUARD_ENTRY.dropLast(1) + core + "}"))
            fail("started")
        } catch (e: JSONException) {
            assertTrue(entries.isEmpty())
        }
    }

    @Test
    fun `an XRay first hop is left to the other process`() {
        start(
            xrayConfig(
                extra = """, "clientEntry": {"protocol": "xray", "xray_config_data": {"config": "{}"},
                "door": {"port": 10808, "user": "u", "password": "p"}}"""
            )
        )

        assertTrue(entries.isEmpty())
        assertEquals(1, core.runs.size)
    }

    @Test
    fun `totals outlive a core restarted after a network change and a new session starts from zero`() {
        start()
        core.inboundUplinks["socks-in"] = 1000
        assertEquals(1000, engine.statistics().txBytes)

        engine.rebindSocket()
        assertEquals(2, core.runs.size)
        assertEquals(42, core.runs.last().descriptor)
        core.inboundUplinks["socks-in"] = 200
        assertEquals(1200, engine.statistics().txBytes)

        engine.stop()
        start()
        core.inboundUplinks["socks-in"] = 50
        assertEquals(50, engine.statistics().txBytes)
    }

    @Test
    fun `what was sent never falls while the core runs`() {
        start()
        core.inboundUplinks["socks-in"] = 250
        assertEquals(250, engine.statistics().txBytes)

        core.inboundUplinks["socks-in"] = 500
        core.uplinks["direct"] = 300

        assertEquals(250, engine.statistics().txBytes)
    }

    @Test
    fun `a snapshot reads the servers, the bypass and the key exchange`() {
        start()
        core.downlinks["proxy"] = 4096
        core.downlinks["direct"] = 64
        core.uplinks["direct"] = 32
        core.inboundUplinks["socks-in"] = 2048
        core.keyShare = 1

        val sample = engine.statistics()

        assertEquals(4096, sample.rxBytes)
        assertEquals(2048 - 32, sample.txBytes)
        assertEquals(sample.txBytes, sample.deliveredBytes)
        assertEquals(64, sample.bypassRxBytes)
        assertEquals(32, sample.bypassTxBytes)
        assertEquals(60, sample.answerWindowSeconds)
        assertEquals(4, sample.postQuantum)

        core.keyShare = 2
        assertEquals(5, engine.statistics().postQuantum)
        core.keyShare = 7
        assertEquals(0, engine.statistics().postQuantum)
    }

    @Test
    fun `a snapshot carries what the bypass did to the handshakes`() {
        start()
        core.bypassAnswer = """{"treated":3,"short":1,"lastShort":"no_position",""" +
            """"stages":[{"engine":"xray","path":"4t","mark":"policy","decided":3,"treated":3}]}"""

        val sample = engine.statistics()

        assertEquals(3, sample.dpiTreated)
        assertEquals(1, sample.dpiShort)
        assertEquals("no_position", sample.dpiLastShort)
        assertEquals("""[{"engine":"xray","path":"4t","mark":"policy","decided":3,"treated":3}]""", sample.dpiStages)
    }

    @Test
    fun `an unreadable bypass answer counts nothing`() {
        start()
        core.bypassAnswer = "{"

        assertEquals(0, engine.statistics().dpiTreated)
        assertEquals("", engine.statistics().dpiStages)
    }

    @Test
    fun `a stop starts the bypass counts of the next session`() {
        start()

        engine.stop()

        assertEquals(1, core.bypassForgotten)
    }

    @Test
    fun `nothing running is an empty snapshot`() {
        assertSame(TunnelStatistics.EMPTY, engine.statistics())
    }

    @Test
    fun `a new socket after a network change resolves the server again, or keeps the last address`() {
        start()
        names[SERVER] = listOf(parseAddress("203.0.113.11"))
        engine.rebindSocket()
        assertEquals("203.0.113.11", serverAddress(core.runs.last()))

        names.remove(SERVER)
        engine.rebindSocket()
        assertEquals("203.0.113.11", serverAddress(core.runs.last()))
        assertEquals(TunnelState.CONNECTED, state.value)
    }

    @Test
    fun `a core that does not start on the new socket is a tunnel error and a stop`() {
        start()
        core.runError = "gone"

        engine.rebindSocket()

        assertEquals(listOf(ErrorCode.TUNNEL_ERROR), errors)
        assertEquals(TunnelState.DISCONNECTED, state.value)
        assertEquals(listOf(42), closed)
    }

    @Test
    fun `a re-raise builds a new interface before the old one is closed`() = runBlocking {
        start()
        state.set(TunnelState.RECONNECTING)

        engine.restartTunnel(builder, protect)

        assertEquals(2, builder.established)
        assertEquals(43, core.runs.last().descriptor)
        assertEquals(listOf(42), closed)
        assertEquals(TunnelState.CONNECTED, state.value)
    }

    @Test
    fun `a re-raise without consent leaves the running core`() = runBlocking {
        start()
        builder.consent = false

        try {
            engine.restartTunnel(builder, protect)
            fail("raised")
        } catch (e: RaiseException) {
            assertEquals(0, core.stops)
            assertTrue(closed.isEmpty())
        }
    }

    @Test
    fun `a re-raise with nothing kept is a session failure`() = runBlocking {
        try {
            engine.restartTunnel(builder, protect)
            fail("raised")
        } catch (e: SessionException) {
            assertEquals(0, builder.established)
        }
        try {
            engine.restartProxy(protect)
            fail("raised")
        } catch (e: SessionException) {
            assertTrue(core.runs.isEmpty())
        }
    }

    private val profile = ProxyProfile("127.0.0.1", 1080, "user", "secret")

    @Test
    fun `a port runs the core without an interface on the profile's inbound`() = runBlocking {
        engine.inputs.proxyProfile = { profile }

        engine.startProxy(xrayConfig()) { true }

        val run = core.runs.single()
        assertNull(run.descriptor)
        val inbound = run.document.getJSONArray("inbounds").getJSONObject(0)
        assertEquals("socks", inbound.getString("protocol"))
        assertEquals(1080, inbound.getInt("port"))
        assertEquals("secret", inbound.getJSONObject("settings").getJSONArray("accounts").getJSONObject(0).getString("pass"))
        assertEquals("127.0.0.1:1080", engine.proxyAddress)
        assertEquals(-1, engine.proxyClients)
        assertEquals(TunnelState.CONNECTED, state.value)
        assertEquals(0, builder.established)

        engine.restartProxy(protect)
        assertEquals(2, core.runs.size)
        assertNull(core.runs.last().descriptor)

        assertFalse(engine.applyConfig(xrayConfig(), { builder }, protect).applied)
        engine.stop()
        assertEquals("", engine.proxyAddress)
    }

    @Test
    fun `a port taken after the check is a busy port rather than a failed raise`() = runBlocking {
        engine.inputs.proxyProfile = { profile }
        core.runError = "failed to listen tcp on 127.0.0.1:1080 > bind: address already in use"
        core.listenRefused = true

        try {
            engine.startProxy(xrayConfig()) { true }
            fail("opened")
        } catch (e: PortBusyException) {
            assertEquals(ErrorCode.PORT_UNAVAILABLE, ErrorCode.of(e))
        }
        assertEquals("", engine.proxyAddress)
    }

    @Test
    fun `a listener refused on an interface session is a failed raise`() {
        core.runError = "failed to listen"
        core.listenRefused = true

        try {
            start()
            fail("started")
        } catch (e: RaiseException) {
            assertEquals(ErrorCode.TUNNEL_ERROR, ErrorCode.of(e))
        }
    }

    @Test
    fun `a port the profile refuses raises nothing`() = runBlocking {
        engine.inputs.proxyProfile = { throw RaiseException("The proxy port has no password") }

        try {
            engine.startProxy(xrayConfig()) { true }
            fail("started")
        } catch (e: RaiseException) {
            assertEquals(ErrorCode.TUNNEL_ERROR, ErrorCode.of(e))
        }
        assertTrue(core.runs.isEmpty())
    }

    @Test
    fun `a new document restarts the core on the same interface`() = runBlocking {
        start()
        val next = xrayConfig(document().put("routing", JSONObject().put("domainStrategy", "IPIfNonMatch")))

        assertTrue(engine.applyConfig(next, { builder }, protect).applied)

        assertEquals(2, core.runs.size)
        assertEquals(42, core.runs.last().descriptor)
        assertEquals("IPIfNonMatch", core.runs.last().document.getJSONObject("routing").getString("domainStrategy"))
        assertEquals(1, builder.established)
        assertTrue(closed.isEmpty())
    }

    @Test
    fun `a new document the core refuses is a tunnel error, a stop and a no`() = runBlocking {
        start()
        core.runError = "bad routing"
        val next = xrayConfig(document().put("routing", JSONObject().put("domainStrategy", "IPIfNonMatch")))

        assertFalse(engine.applyConfig(next, { builder }, protect).applied)

        assertEquals(listOf(ErrorCode.TUNNEL_ERROR), errors)
        assertEquals(TunnelState.DISCONNECTED, state.value)
    }

    @Test
    fun `new apps build a new interface, and one refused leaves the old session whole`() = runBlocking {
        start()
        val apps = xrayConfig(extra = """, "appSplitTunnelType": 2, "splitTunnelApps": ["org.example.bank"]""")

        builder.consent = false
        try {
            engine.applyConfig(apps, { builder }, protect)
            fail("changed")
        } catch (e: RaiseException) {
            assertEquals(1, core.runs.size)
            assertEquals(0, core.stops)
        }

        builder.consent = true
        assertTrue(engine.applyConfig(apps, { builder }, protect).applied)
        assertEquals(43, core.runs.last().descriptor)
        assertEquals(listOf(42), closed)
        assertEquals(3, looked.count { it == SERVER })
    }

    @Test
    fun `the address that answered a start is no part of the session a change is weighed against`() = runBlocking {
        start(xrayConfig(extra = ANSWERED))

        assertTrue(engine.applyConfig(xrayConfig(), { builder }, protect).applied)
    }

    @Test
    fun `a new name or notification is taken without the core and without resolving the server again`() = runBlocking {
        start()
        val lookups = looked.count { it == SERVER }
        names.remove(SERVER)

        val renamed = xrayConfig(extra = """, "description": "Home", "quietNotification": true""")
        val answer = engine.applyConfig(renamed, { builder }, protect)

        assertTrue(answer.applied)
        assertFalse(answer.flowsDropped)
        assertEquals(1, core.runs.size)
        assertEquals(lookups, looked.count { it == SERVER })
    }

    /** What the session does with the flows of [app] now. */
    private fun verdictOn(app: String): String =
        JSONObject(checkNotNull(engine.explainRoute("example.org", emptyList(), app))).getJSONObject("app").getString("verdict")

    @Test
    fun `a pause is given and taken back on the running core, and the next change is weighed against it`() = runBlocking {
        val blocked = """, "blockedApps": ["org.example.game"]"""
        start(xrayConfig(extra = blocked))
        assertEquals("blocked", verdictOn("org.example.game"))

        val paused = """$blocked, "blockedAppsUntil": {"org.example.game": ${System.currentTimeMillis() + 60_000}}"""
        assertTrue(engine.applyConfig(xrayConfig(extra = paused), { builder }, protect).applied)
        assertEquals("rules", verdictOn("org.example.game"))

        assertTrue(engine.applyConfig(xrayConfig(extra = blocked), { builder }, protect).applied)
        assertEquals("blocked", verdictOn("org.example.game"))
        assertEquals(1, core.runs.size)
        assertEquals(1, builder.established)

        assertTrue(engine.applyConfig(movedConfig(blocked), { builder }, protect).applied)
        assertEquals(1, core.swaps.size)
        assertTrue(engine.applyConfig(movedConfig(), { builder }, protect).applied)
        assertEquals(2, builder.established)
        assertEquals("rules", verdictOn("org.example.game"))
    }

    @Test
    fun `an app installed again under its uid is new to the core and to the screen, a change of the notification since or not`() = runBlocking {
        fun install(at: Long) = shadowOf(context.packageManager).installPackage(
            PackageInfo().apply {
                packageName = "org.example.game"
                firstInstallTime = at
                applicationInfo = ApplicationInfo().apply {
                    packageName = "org.example.game"
                    uid = 10_123
                }
            }
        )
        val newBlocked = """, "blockNewAppsSince": 1000"""
        install(at = 500)
        start(xrayConfig(extra = newBlocked))
        assertEquals("rules", verdictOn("org.example.game"))

        assertTrue(coreLets("org.example.game"))
        assertTrue(engine.applyConfig(xrayConfig(extra = """$newBlocked, "quietNotification": true"""), { builder }, protect).applied)

        install(at = 2_000)
        engine.packageAdded("org.example.game")

        assertEquals("blocked", verdictOn("org.example.game"))
        assertFalse(coreLets("org.example.game"))
        assertEquals(1, core.runs.size)
    }

    @Test
    fun `a change outside what a session takes is refused`() = runBlocking {
        start()

        assertFalse(engine.applyConfig(xrayConfig(extra = """, "protocolVersion": 2"""), { builder }, protect).applied)
        assertEquals(1, core.runs.size)
    }

    @Test
    fun `a strict split hands the core its guard on every start`() = runBlocking {
        start(xrayConfig(extra = """, "appSplitTunnelType": 2, "splitTunnelApps": ["org.example.bank"]"""))

        assertNotNull(core.runs.single().owner)
        core.inboundUplinks["socks-in"] = 1
        assertEquals("active", engine.statistics().strictSplit)

        engine.rebindSocket()
        assertNotNull(core.runs.last().owner)
    }

    @Test
    fun `questions go to the core by the tunnel's tags while it runs`() {
        assertNull(engine.resolverAnswers("1.1.1.1"))
        assertEquals(false, engine.reachedWithin(5_000))
        assertNull(engine.askThroughTunnel("example.org", "1.1.1.1"))

        start()

        assertEquals(true, engine.reachedWithin(5_000))
        assertEquals(true, engine.resolverAnswers("2606:4700:4700:0:0:0:0:1111"))
        assertEquals(true, engine.resolverAnswers("1.1.1.1", datagram = true))
        assertNull("the core asks its resolvers by its own routing", engine.checkResolver("1.1.1.1", "https"))
        assertEquals("{}", engine.askThroughTunnel("example.org", "1.1.1.1"))
        assertEquals(
            listOf(
                "answers proxy 5000",
                "resolver proxy 2606:4700:4700::1111 4000",
                "resolver proxy 1.1.1.1 4000 udp",
                "lookup proxy example.org 1.1.1.1 4000",
            ),
            core.asked
        )
        assertNull(engine.recentNames())
    }

    @Test
    fun `a route is explained without a session, and an empty answer is not known`() {
        assertEquals("""{"route": "tunnel"}""", engine.explainRoute("example.org", listOf("203.0.113.7", "2001:db8::7")))
        assertEquals("route example.org 203.0.113.7,2001:db8::7", core.asked.single())

        core.routeAnswer = ""
        assertNull(engine.explainRoute("example.org", emptyList()))
    }

    @Test
    fun `the core hears of the connected networks before each start and on each change`() {
        start(xrayConfig(extra = """, "bypassLocalNetwork": true, "connectedLocalNetworks": ["192.168.0.0/16"]"""))
        assertEquals(listOf(""), core.connected)

        engine.setUnderlayAddresses(listOf(Subnet.parse("192.168.1.23/24")))

        assertEquals(listOf("", "192.168.1.0/24"), core.connected)
    }

    @Test
    fun `a stop closes the interface and says disconnected`() {
        start()

        engine.stop()

        assertEquals(1, core.stops)
        assertEquals(listOf(42), closed)
        assertEquals(TunnelState.DISCONNECTED, state.value)
        assertSame(TunnelStatistics.EMPTY, engine.statistics())
    }

    @Test
    fun `a stop with nothing up still says disconnected`() {
        engine.stop()

        assertEquals(0, core.stops)
        assertEquals(TunnelState.DISCONNECTED, state.value)
    }

    @Test
    fun `xray and ssxray share one engine object`() {
        val shared = XrayEngine.shared

        assertSame(shared.get(), shared.get())
    }

    /** The session moved to another server: its name, and its address in the document. */
    private fun movedConfig(extra: String = ""): JSONObject {
        names["other.example"] = listOf(parseAddress("203.0.113.20"))
        val moved = document()
        moved.getJSONArray("outbounds").getJSONObject(0).getJSONObject("settings").put("address", "other.example")
        return xrayConfig(moved, extra).put("hostName", "other.example")
    }

    @Test
    fun `another server is swapped into the running core, with no new interface and no flow dropped`() = runBlocking {
        start()
        core.inboundUplinks["socks-in"] = 1000

        val answer = engine.applyConfig(movedConfig(), { builder }, protect)

        assertTrue(answer.applied)
        assertFalse(answer.flowsDropped)
        assertEquals("203.0.113.20", core.swaps.single().getJSONArray("outbounds").getJSONObject(0).getJSONObject("settings").getString("address"))
        assertEquals(1, core.runs.size)
        assertEquals(0, core.stops)
        assertEquals(1, builder.established)
        assertEquals(1000, engine.statistics().txBytes)
        assertFalse(configFile().exists())
    }

    @Test
    fun `outbounds the core does not swap are taken by a restart on the same interface`() = runBlocking {
        start()
        core.swapAnswer = OUTBOUNDS_DIFFER

        val answer = engine.applyConfig(movedConfig(), { builder }, protect)

        assertTrue(answer.applied)
        assertTrue(answer.flowsDropped)
        assertEquals(1, core.swapsAsked)
        assertEquals(2, core.runs.size)
        assertEquals(42, core.runs.last().descriptor)
        assertEquals(1, builder.established)
    }

    @Test
    fun `a swap the core fails leaves the running session as it was`() = runBlocking {
        start()
        core.swapAnswer = "the outbound proxy: no address"

        val answer = engine.applyConfig(movedConfig(), { builder }, protect)

        assertFalse(answer.applied)
        assertEquals(LiveWait.SERVER, answer.waitsFor)
        assertEquals(1, core.runs.size)
        assertEquals(0, core.stops)
        assertTrue(errors.isEmpty())

        core.swapAnswer = null
        assertTrue(engine.applyConfig(movedConfig(), { builder }, protect).applied)
    }

    @Test
    fun `a swap that replaced an outbound sharing one connection among its flows says they ended`() = runBlocking {
        start()
        core.swapAnswer = FLOWS_DROPPED

        val answer = engine.applyConfig(movedConfig(), { builder }, protect)

        assertTrue(answer.applied)
        assertTrue(answer.flowsDropped)
        assertEquals(1, core.runs.size)
        assertEquals(0, core.stops)
    }

    /** The session's document with a selector's outbound after its own. */
    private fun withSelector(outbound: String): JSONObject {
        val document = document()
        document.getJSONArray("outbounds").put(JSONObject(outbound).put("tag", "sel-work"))
        return xrayConfig(document)
    }

    private val selectorServer = """{"protocol": "vless", "settings": {"address": "$SERVER", "port": 8443}}"""

    @Test
    fun `a selector moved off its server is swapped, counting on past the tunnel and asked no more`() = runBlocking {
        start(withSelector(selectorServer))
        core.downlinks["proxy"] = 1000
        core.downlinks["sel-work"] = 500
        core.uplinks["sel-work"] = 200
        core.inboundUplinks["socks-in"] = 700
        assertEquals(1500, engine.statistics().rxBytes)

        val answer = engine.applyConfig(withSelector("""{"protocol": "freedom"}"""), { builder }, protect)

        assertTrue(answer.applied)
        assertFalse(answer.flowsDropped)
        assertEquals(1, core.runs.size)
        core.downlinks["sel-work"] = 800
        core.uplinks["sel-work"] = 260
        core.inboundUplinks["socks-in"] = 790
        val sample = engine.statistics()
        assertEquals(1500, sample.rxBytes)
        assertEquals(730, sample.txBytes)
        assertEquals(300, sample.bypassRxBytes)
        assertEquals(60, sample.bypassTxBytes)
        assertEquals(true, engine.reachedWithin(5_000))
        assertEquals("answers proxy 5000", core.asked.last())
    }

    @Test
    fun `a selector's server counts as the tunnel, and what judges the session leaves it out`() = runBlocking {
        val config = withSelector(selectorServer)
        config.getJSONObject("xray_config_data").put("tunnelOutbounds", JSONArray(listOf("proxy")))
        start(config)
        core.downlinks["proxy"] = 1000
        core.downlinks["sel-work"] = 500
        core.uplinks["sel-work"] = 200
        core.inboundUplinks["socks-in"] = 700

        val sample = engine.statistics()

        assertEquals(1500, sample.rxBytes)
        assertEquals(1000, sample.ownRxBytes)
        assertEquals(700, sample.txBytes)
        assertEquals(500, sample.ownTxBytes)
        assertEquals(500, sample.deliveredBytes)
        engine.reachedWithin(5_000)
        assertEquals("answers proxy 5000", core.asked.last())
    }

    @Test
    fun `a blocked selector put on a server counts as the tunnel from where it stood`() = runBlocking {
        start(withSelector("""{"protocol": "blackhole"}"""))
        core.uplinks["sel-work"] = 40
        core.inboundUplinks["socks-in"] = 100
        assertEquals(60, engine.statistics().txBytes)
        assertEquals(0, engine.statistics().bypassTxBytes)

        assertTrue(engine.applyConfig(withSelector(selectorServer), { builder }, protect).applied)

        assertEquals(1, core.runs.size)
        core.uplinks["sel-work"] = 140
        core.downlinks["sel-work"] = 900
        core.inboundUplinks["socks-in"] = 300
        val sample = engine.statistics()
        assertEquals(900, sample.rxBytes)
        assertEquals(260, sample.txBytes)
        engine.reachedWithin(5_000)
        assertEquals("answers proxy,sel-work 5000", core.asked.last())
    }

    @Test
    fun `a document with an application rule hands the core a namer, and one without hands none`() {
        start()
        assertNull(core.runs.single().namer)
        engine.stop()

        val document = document().put(
            "routing",
            JSONObject("""{"rules": [{"type": "field", "process": ["org.example.browser"], "outboundTag": "proxy"}]}"""),
        )
        start(xrayConfig(document))

        assertNotNull(core.runs.last().namer)
        engine.rebindSocket()
        assertNotNull(core.runs.last().namer)
    }

    @Test
    fun `a session behind a first hop restarts its core for a new server`() = runBlocking {
        start(xrayConfig(extra = WIREGUARD_ENTRY))

        assertTrue(engine.applyConfig(movedConfig(WIREGUARD_ENTRY), { builder }, protect).applied)

        assertEquals(0, core.swapsAsked)
        assertEquals(2, core.runs.size)
        assertEquals(1, builder.established)
    }

    @Test
    fun `another interface size takes a new interface`() = runBlocking {
        start()

        val answer = engine.applyConfig(xrayConfig(extra = """, "mtu": 1280"""), { builder }, protect)

        assertTrue(answer.applied)
        assertTrue(answer.flowsDropped)
        assertEquals(0, core.swapsAsked)
        assertEquals(2, builder.established)
        assertEquals(1280, builder.mtu)
        assertEquals(43, core.runs.last().descriptor)
        assertEquals(listOf(42), closed)
    }

    @Test
    fun `a new core that fails on the same interface gives way to the previous session`() = runBlocking {
        start()
        core.swapAnswer = OUTBOUNDS_DIFFER
        core.runErrors += "bad outbound"

        val answer = engine.applyConfig(movedConfig(), { builder }, protect)

        assertFalse(answer.applied)
        assertEquals(LiveWait.SERVER, answer.waitsFor)
        assertEquals(3, core.runs.size)
        assertEquals(core.runs.first().document.toString(), core.runs.last().document.toString())
        assertEquals(42, core.runs.last().descriptor)
        assertTrue(closed.isEmpty())
        assertTrue(errors.isEmpty())
        assertEquals(TunnelState.CONNECTED, state.value)

        core.swapAnswer = null
        assertTrue(engine.applyConfig(movedConfig(), { builder }, protect).applied)
        assertEquals(1, core.swaps.size)
    }

    @Test
    fun `a new core that fails on a new interface gives way to the previous session on one more`() = runBlocking {
        start()
        core.runErrors += "bad outbound"

        val answer = engine.applyConfig(xrayConfig(extra = """, "mtu": 1280"""), { builder }, protect)

        assertFalse(answer.applied)
        assertEquals(LiveWait.SERVER, answer.waitsFor)
        assertEquals(3, builder.established)
        assertEquals(1500, builder.mtu)
        assertEquals(44, core.runs.last().descriptor)
        assertEquals(core.runs.first().document.toString(), core.runs.last().document.toString())
        assertEquals(listOf(43, 42), closed)
        assertTrue(errors.isEmpty())
        assertEquals(TunnelState.CONNECTED, state.value)
    }

    @Test
    fun `a previous session that does not come up again either ends the session`() = runBlocking {
        start()
        core.runError = "bad outbound"

        val answer = engine.applyConfig(xrayConfig(extra = """, "mtu": 1280"""), { builder }, protect)

        assertFalse(answer.applied)
        assertNull(answer.waitsFor)
        assertEquals(3, core.runs.size)
        assertEquals(listOf(ErrorCode.TUNNEL_ERROR), errors)
        assertEquals(TunnelState.DISCONNECTED, state.value)
        assertEquals(listOf(43, 44, 42), closed)
    }

    private fun serverAddress(run: CoreRun): String =
        run.document.getJSONArray("outbounds").getJSONObject(0).getJSONObject("settings").getString("address")

    /** Names [app] as the owner of every flow: the system service here gives every flow one uid. */
    private fun coreLets(app: String): Boolean = answerOn(app, "198.51.100.7", local = false) == LibXray.FlowAdmitted

    private fun answerOn(app: String, address: String, local: Boolean): Long {
        val source = InetSocketAddress(InetAddress.getByName("10.8.1.2"), 40000)
        val target = InetSocketAddress(InetAddress.getByName(address), 443)
        val uid = checkNotNull(context.getSystemService(ConnectivityManager::class.java))
            .getConnectionOwnerUid(OsConstants.IPPROTO_TCP, source, target)
        shadowOf(context.packageManager).setPackagesForUid(uid, app)
        return checkNotNull(core.runs.last().owner)
            .admit("tcp", "10.8.1.2", 40000, address, 443, local)
    }

    @Test
    fun `the core holds a blocked app to the local network and refuses it elsewhere`() {
        start(xrayConfig(extra = """, "blockedApps": ["org.example.game"]"""))

        assertEquals(LibXray.FlowAdmittedLocally, answerOn("org.example.game", "192.168.1.1", local = true))
        assertEquals(LibXray.FlowRefused, answerOn("org.example.game", "198.51.100.7", local = false))
        assertEquals(LibXray.FlowAdmitted, answerOn("org.example.browser", "192.168.1.1", local = true))
    }

    @Test
    fun `a pause reaches the running core with the change it came with, and not with a refused one`() = runBlocking {
        val blocked = """, "blockedApps": ["org.example.game"]"""
        val paused = """$blocked, "blockedAppsUntil": {"org.example.game": ${System.currentTimeMillis() + 60_000}}"""
        start(xrayConfig(extra = blocked))

        core.swapAnswer = "the core refused"
        assertFalse(engine.applyConfig(movedConfig(paused), { builder }, protect).applied)
        assertEquals("blocked", verdictOn("org.example.game"))
        assertFalse(coreLets("org.example.game"))

        core.swapAnswer = null
        assertTrue(engine.applyConfig(movedConfig(paused), { builder }, protect).applied)
        assertEquals("rules", verdictOn("org.example.game"))
        assertTrue(coreLets("org.example.game"))
        assertEquals(1, core.runs.size)
    }
}
