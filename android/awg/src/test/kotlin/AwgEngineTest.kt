package io.verqis.client.awg

import android.content.Context
import android.net.ConnectivityManager
import android.system.OsConstants
import io.verqis.client.engines.awgrouter.Awgrouter
import io.verqis.client.protocol.CodedException
import io.verqis.client.protocol.ErrorCode
import io.verqis.client.protocol.HopBand
import io.verqis.client.protocol.PortBusyException
import io.verqis.client.protocol.ProxyGuest
import io.verqis.client.protocol.ProxyProfile
import io.verqis.client.protocol.RaiseException
import io.verqis.client.protocol.SessionException
import io.verqis.client.protocol.SessionState
import io.verqis.client.protocol.SessionStep
import io.verqis.client.protocol.TrafficCover
import io.verqis.client.protocol.TunnelState
import io.verqis.client.protocol.TunnelStatistics
import io.verqis.client.util.NO_METERED_CEILING
import io.verqis.client.util.SecondChannelState
import io.verqis.client.util.Subnet
import io.verqis.client.util.parseAddress
import io.verqis.client.wireguard.WireGuardFamily
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.UnknownHostException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.runBlocking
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

private const val SILENT = 0L
private const val ANSWERED = """, "answeringAddress": "198.51.100.8""""

@RunWith(RobolectricTestRunner::class)
class AwgEngineTest {

    private val context: Context = RuntimeEnvironment.getApplication()
    private val state = SessionState(TunnelState.CONNECTING)
    private val errors = mutableListOf<ErrorCode>()
    private val events = mutableListOf<String>()
    private val routers = mutableListOf<FakeRouter>()
    private var shapeRouter: (FakeRouter) -> Unit = {}
    private val pauses = mutableListOf<Long>()
    private val statesDuringPauses = mutableListOf<TunnelState>()
    private var pauseHook: suspend (Long) -> Unit = {}
    private val door = FakeDoor(events)
    private val builder = FakeBuilder(events)
    private var server: InetAddress = parseAddress("203.0.113.10")
    private var loads = 0
    private val protect: (Int) -> Boolean = { true }

    private fun engineFor(family: WireGuardFamily) = AwgEngine(
        family,
        door,
        { protect, bind -> FakeRouter(routers.size + 1, events, protect, bind).also { shapeRouter(it); routers += it } },
        { loads++ },
        { millis ->
            pauses += millis
            statesDuringPauses += state.value
            pauseHook(millis)
        },
        Dispatchers.Unconfined,
    ).apply {
        initialize(context, state) { errors += it.code }
        inputs.linkMtu = 1500
        serverOf = { server }
    }

    private val engine = engineFor(WireGuardFamily.WIREGUARD)

    private val router: FakeRouter get() = routers.last()

    @Before
    fun setUp() {
        pauses.clear()
    }

    private fun started(): RouterStart = checkNotNull(router.started)

    private fun start(config: JSONObject = awgConfig()) = runBlocking { engine.startTunnel(config, builder, protect) }

    private fun assertBadConfig(field: String, read: () -> Unit) {
        try {
            read()
            fail("started")
        } catch (e: Exception) {
            assertEquals(ErrorCode.INVALID_CONFIG, ErrorCode.of(e))
            assertTrue("${e.message} names $field", field in e.message.orEmpty())
        }
    }

    @Test
    fun `a start hands the router the interface, the server's text and the policy, and the handshake raises the session`() {
        start()

        val started = started()
        assertEquals(42, started.descriptor)
        assertEquals(1420, started.mtu)
        assertEquals("10.8.1.2/32", started.addresses)
        assertTrue(started.configuration.startsWith("private_key="))
        assertTrue("endpoint=203.0.113.10:51820\n" in started.configuration)
        assertEquals("1.1.1.1", started.resolverUpstream)
        assertEquals("", started.resolverAddresses)
        assertEquals(0, started.extraChannels)
        assertTrue(JSONObject(started.policy).has("rules"))
        assertEquals(TunnelState.CONNECTED, state.value)
        assertEquals(1, loads)
    }

    @Test
    fun `the first hop and the door are named, and the hops and cover set, around the start`() {
        start()

        assertEquals(
            listOf("connected ", "resolvers ", "entries", "door   ", "start 42", "hopping", "cover"),
            router.calls
        )
        assertEquals(listOf(listOf(0, 0, 0, 0, 0)), router.hops)
    }

    @Test
    fun `a second start while a session is up raises nothing`() {
        start()

        start()

        assertEquals(1, routers.size)
        assertEquals(1, builder.established)
    }

    @Test
    fun `a server that resolves nowhere is its own failure before anything is built`() {
        engine.serverOf = { throw UnknownHostException("nothing answered") }

        try {
            start()
            fail("started")
        } catch (e: CodedException) {
            assertEquals(ErrorCode.SERVER_UNRESOLVED, ErrorCode.of(e))
        }
        assertTrue(routers.isEmpty())
        assertEquals(0, builder.established)
    }

    @Test
    fun `a re-raise where the name does not resolve keeps the last address`() = runBlocking {
        start()
        engine.serverOf = { throw UnknownHostException("nothing answered") }

        engine.restartTunnel(builder, protect)

        assertEquals(2, routers.size)
        assertTrue("endpoint=203.0.113.10:51820\n" in started().configuration)
    }

    @Test
    fun `a re-raise resolves the server again`() = runBlocking {
        start()
        server = parseAddress("203.0.113.11")

        engine.restartTunnel(builder, protect)

        assertTrue("endpoint=203.0.113.11:51820\n" in started().configuration)
    }

    @Test
    fun `a start dials the address that answered and a re-raise looks the name up again`() = runBlocking {
        val reached = mutableListOf<SessionStep>()
        engine.inputs.reached = { reached += it }
        start(awgConfig(extra = ANSWERED))
        assertTrue("endpoint=198.51.100.8:51820\n" in started().configuration)
        assertEquals(listOf(SessionStep.RESOLVED, SessionStep.INTERFACE), reached)
        server = parseAddress("203.0.113.11")

        engine.restartTunnel(builder, protect)

        assertTrue("endpoint=203.0.113.11:51820\n" in started().configuration)
    }

    @Test
    fun `the address that answered is no setting a live change would wait on`() = runBlocking {
        start(awgConfig(extra = ANSWERED))
        val next = awgConfig(extra = """, "domainRules": [{"kind": "ip", "value": "10.0.0.0/8", "direction": "bypass"}]""")

        assertTrue(engine.applyConfig(next, { builder }, protect).applied)
        assertEquals(1, routers.size)
    }

    @Test
    fun `a re-raise whose lookup outlasts a stop raises nothing`() = runBlocking {
        start()
        engine.serverOf = {
            engine.stop()
            server
        }

        engine.restartTunnel(builder, protect)

        assertEquals(1, routers.size)
        assertEquals(1, builder.established)
        assertEquals(TunnelState.DISCONNECTED, state.value)
    }

    @Test
    fun `a re-raise whose lookup outlasts a stop and the next start leaves that session up`() = runBlocking {
        start()
        engine.serverOf = {
            engine.serverOf = { server }
            engine.stop()
            runBlocking { engine.startTunnel(awgConfig(), builder, protect) }
            server
        }

        engine.restartTunnel(builder, protect)

        assertEquals(2, routers.size)
        assertFalse(routers[1].stopped)
        assertEquals(2, builder.established)
    }

    @Test
    fun `a re-raise lowers the old router only once the new interface stands`() = runBlocking {
        start()
        events.clear()

        engine.restartTunnel(builder, protect)

        assertTrue(events.indexOf("establish 43") < events.indexOf("router 1 stop"))
        assertTrue(events.indexOf("router 1 stop") < events.indexOf("router 2 start 43"))
        assertTrue(routers[0].stopped)
        assertFalse(routers[1].stopped)
    }

    @Test
    fun `a re-raise the system refuses leaves the old session and puts back what it changed`() = runBlocking {
        start(awgConfig(extra = """, "domainRules": [{"kind": "domain", "value": "example.org", "direction": "bypass"}]"""))
        val resolvers = engine.ownResolvers
        val mtu = engine.interfaceMtu
        assertEquals(listOf(parseAddress("198.18.0.53")), resolvers)
        builder.consent = false
        engine.inputs.linkMtu = 1300

        try {
            engine.restartTunnel(builder, protect)
            fail("raised")
        } catch (e: RaiseException) {
            assertFalse(routers[0].stopped)
        }
        assertEquals(resolvers, engine.ownResolvers)
        assertEquals(mtu, engine.interfaceMtu)
    }

    @Test
    fun `a router that does not start is a raise failure`() {
        shapeRouter = { it.startFailure = IllegalStateException("bad key") }

        try {
            start()
            fail("started")
        } catch (e: RaiseException) {
            assertEquals(ErrorCode.TUNNEL_ERROR, ErrorCode.of(e))
        }
        assertTrue(router.stopped)
    }

    @Test
    fun `a re-raise with nothing kept is a session failure`() = runBlocking {
        try {
            engine.restartTunnel(builder, protect)
            fail("raised")
        } catch (e: SessionException) {
            assertTrue(routers.isEmpty())
        }
    }

    @Test
    fun `numbers beside the session that do not read are a bad config`() {
        assertBadConfig("portHopping.from") { start(awgConfig(extra = """, "portHopping": {"from": "x", "to": 2}""")) }
        assertBadConfig("trafficCover.minSize") { start(awgConfig(extra = """, "trafficCover": {"mode": "quiet", "minSize": "x"}""")) }
        assertBadConfig("pqPsk.port") { start(awgConfig(extra = """, "pqPsk": {"address": "10.8.1.1", "port": "x"}""")) }
        assertTrue(routers.isEmpty())
    }

    @Test
    fun `a silent server keeps the session connecting for ninety seconds, then is a handshake timeout`() {
        shapeRouter = { it.handshake = SILENT }

        start()

        assertEquals(90_000L, pauses.sum())
        assertTrue(statesDuringPauses.all { it == TunnelState.CONNECTING })
        assertEquals(TunnelState.DISCONNECTED, state.value)
        assertEquals(listOf(ErrorCode.HANDSHAKE_TIMEOUT), errors)
        assertTrue(router.stopped)
    }

    @Test
    fun `the watch of a replaced session leaves without a word`() = runBlocking {
        shapeRouter = { it.handshake = SILENT }
        val held = CompletableDeferred<Unit>()
        pauseHook = { if (pauses.size == 3) held.await() }
        start()
        shapeRouter = {}

        engine.restartTunnel(builder, protect)
        held.complete(Unit)

        assertTrue(errors.isEmpty())
        assertEquals(TunnelState.CONNECTED, state.value)
        assertFalse(routers[1].stopped)
    }

    @Test
    fun `a router that fails while the handshake is awaited is a tunnel error`() {
        shapeRouter = { it.handshakeFails = true }

        start()

        assertEquals(listOf(ErrorCode.TUNNEL_ERROR), errors)
        assertEquals(TunnelState.DISCONNECTED, state.value)
    }

    @Test
    fun `the handshake is asked every second for ten seconds, then every five`() {
        assertEquals(1_000L, handshakeStep(0))
        assertEquals(1_000L, handshakeStep(9_000))
        assertEquals(5_000L, handshakeStep(10_000))
        assertEquals(5_000L, handshakeStep(85_000))

        val steps = generateSequence(0L to handshakeStep(0)) { (elapsed, step) -> (elapsed + step).let { it to handshakeStep(it) } }
            .takeWhile { it.first < 90_000 }
            .map { it.second }
            .toList()
        assertEquals(90_000L, steps.sum())
        assertEquals(26, steps.size)
    }

    @Test
    fun `a stop lowers the router and the door and says disconnected`() {
        start(awgConfig(extra = xrayEntry))

        engine.stop()

        assertTrue(router.stopped)
        assertFalse(door.open)
        assertEquals(TunnelState.DISCONNECTED, state.value)
        assertSame(TunnelStatistics.EMPTY, engine.statistics())
    }

    @Test
    fun `a stop with nothing up says disconnected all the same`() {
        state.set(TunnelState.DISCONNECTING)

        engine.stop()

        assertEquals(TunnelState.DISCONNECTED, state.value)
    }

    private val profile = ProxyProfile("127.0.0.1", 1080, "user", "secret")

    @Test
    fun `a port listens where the profile says and is up at once`() = runBlocking {
        engine.inputs.proxyProfile = { profile }
        shapeRouter = { it.handshake = SILENT }

        engine.startProxy(awgConfig(), protect)

        assertEquals("127.0.0.1:1080", router.listened)
        assertEquals("127.0.0.1:1080", engine.proxyAddress)
        assertEquals(2, engine.proxyClients)
        assertEquals(TunnelState.CONNECTED, state.value)
        assertTrue(pauses.isEmpty())
        assertEquals(0, builder.established)
    }

    @Test
    fun `a port runs hops, cover, the post-quantum peer and the first hop as a tunnel does`() = runBlocking {
        engine.inputs.proxyProfile = { profile }
        val extra = xrayEntry + """, "portHopping": {"from": 40000, "to": 40100}, "trafficCover": {"mode": "quiet"},
            "pqPsk": {"address": "10.8.1.1", "port": 9000}"""

        engine.startProxy(awgConfig(extra = extra), protect)

        assertEquals(listOf(listOf(40000, 40100, 0, 0, 0)), router.hops)
        assertEquals(listOf("quiet 1.1.1.1"), router.covers)
        assertTrue("post-quantum 10.8.1.1 9000" in router.calls)
        assertTrue("door 127.0.0.1:10808 u p" in router.calls)
        assertTrue(door.open)
    }

    @Test
    fun `a port taken after the check is a busy port rather than a failed raise`() = runBlocking {
        engine.inputs.proxyProfile = { profile }
        shapeRouter = {
            it.startFailure = IllegalStateException("bind: address already in use")
            it.portRefused = true
        }

        try {
            engine.startProxy(awgConfig(), protect)
            fail("opened")
        } catch (e: PortBusyException) {
            assertEquals(ErrorCode.PORT_UNAVAILABLE, ErrorCode.of(e))
        }
        assertTrue(router.stopped)
    }

    @Test
    fun `a port whose router fails otherwise is a failed raise`() = runBlocking {
        engine.inputs.proxyProfile = { profile }
        shapeRouter = { it.startFailure = IllegalStateException("bad key") }

        try {
            engine.startProxy(awgConfig(), protect)
            fail("opened")
        } catch (e: RaiseException) {
            assertEquals(ErrorCode.TUNNEL_ERROR, ErrorCode.of(e))
        }
        assertTrue(router.stopped)
    }

    @Test
    fun `a port raised again lowers the old one first`() = runBlocking {
        engine.inputs.proxyProfile = { profile }
        engine.startProxy(awgConfig(), protect)

        engine.restartProxy(protect)

        assertTrue(routers[0].stopped)
        assertEquals("127.0.0.1:1080", routers[1].listened)
        assertEquals(TunnelState.CONNECTED, state.value)
        assertFalse(engine.rebuildInterface(builder, protect))
    }

    private fun guest(id: String, until: Long = 0L) = ProxyGuest(id, "user-$id", "secret", until, localNetwork = false)

    @Test
    fun `a shared port raised again lets in the guests whose time is not over`() = runBlocking {
        engine.inputs.proxyProfile = { profile.copy(host = "0.0.0.0") }
        engine.startProxy(awgConfig(), protect)
        assertEquals(emptyList<ProxyGuest>(), engine.proxyGuests)
        assertTrue(engine.admitProxyGuest(guest("1")))
        assertTrue(engine.admitProxyGuest(guest("2")))
        assertTrue(engine.revokeProxyGuest("2"))
        assertFalse(engine.revokeProxyGuest("2"))

        engine.restartProxy(protect)

        assertEquals(listOf("1"), routers[1].guests)
        assertEquals(listOf("1"), engine.proxyGuests?.map { it.id })
        assertTrue(engine.admitProxyGuest(guest("3", until = 1L)))
        assertEquals(listOf("1"), engine.proxyGuests?.map { it.id })

        engine.stop()
        engine.startProxy(awgConfig(), protect)

        assertTrue(router.guests.isEmpty())
        assertEquals(emptyList<ProxyGuest>(), engine.proxyGuests)
    }

    @Test
    fun `a port of the device alone takes no guests, and a refused one is not listed`() = runBlocking {
        engine.inputs.proxyProfile = { profile }
        engine.startProxy(awgConfig(), protect)
        assertNull(engine.proxyGuests)
        assertFalse(engine.admitProxyGuest(guest("1")))
        engine.stop()
        engine.inputs.proxyProfile = { profile.copy(host = "0.0.0.0") }
        shapeRouter = { it.refusesGuests = true }
        engine.startProxy(awgConfig(), protect)

        assertFalse(engine.admitProxyGuest(guest("1")))

        assertEquals(emptyList<ProxyGuest>(), engine.proxyGuests)
        assertFalse("secret" in guest("1").toString())
    }

    @Test
    fun `a port raised again after a stop and the next start during its lookup leaves that port`() = runBlocking {
        engine.inputs.proxyProfile = { profile }
        engine.startProxy(awgConfig(), protect)
        engine.serverOf = {
            engine.serverOf = { server }
            engine.stop()
            runBlocking { engine.startProxy(awgConfig(), protect) }
            server
        }

        engine.restartProxy(protect)

        assertEquals(2, routers.size)
        assertFalse(routers[1].stopped)
    }

    @Test
    fun `a port takes no second channel`() {
        assertFalse(engine.takesSecondChannel(JSONObject("""{"dualPath": "always", "proxy": {"port": 1080}}""")))
        assertTrue(engine.takesSecondChannel(JSONObject("""{"dualPath": "always"}""")))
        assertTrue(engine.takesSecondChannel(JSONObject("""{"dualPath": "handover"}""")))
        assertFalse(engine.takesSecondChannel(JSONObject("""{"dualPath": "sometimes"}""")))
    }

    @Test
    fun `a session without room forgets the channel and retries nothing`() {
        start()
        shapeRouter = {}
        router.refusesChannels = true
        engine.inputs.secondChannel = SecondChannelState.OFFERED

        engine.setSecondChannel(42, metered = true)

        assertEquals(listOf(0L, 42L), router.channels)
        assertTrue(pauses.isEmpty())
        assertEquals("noRoom", engine.statistics().secondChannel)
        assertFalse(engine.statistics().secondChannelMetered)
    }

    @Test
    fun `a refused channel is tried after 1, 2, 4, 8, 16 and 30 seconds, then said refused until asked again`() {
        start(awgConfig(extra = """, "dualPath": "handover""""))
        assertEquals(1, started().extraChannels)
        router.refusesChannels = true
        engine.inputs.secondChannel = SecondChannelState.OFFERED

        engine.setSecondChannel(42, metered = false)

        assertEquals(listOf(1_000L, 2_000L, 4_000L, 8_000L, 16_000L, 30_000L), pauses)
        assertEquals(listOf(0L) + List(7) { 42L }, router.channels)
        assertEquals("refused", engine.statistics().secondChannel)

        engine.retrySecondChannel()
        assertEquals(12, pauses.size)
        assertEquals(14, router.channels.size)
    }

    @Test
    fun `a new channel cancels the retries of the last`() {
        start(awgConfig(extra = """, "dualPath": "always""""))
        router.refusesChannels = true
        pauseHook = { awaitCancellation() }

        engine.setSecondChannel(42, metered = false)
        engine.setSecondChannel(43, metered = true)

        assertEquals(listOf(0L, 42L, 43L), router.channels)
        assertEquals(2, pauses.size)
        engine.stop()
    }

    @Test
    fun `a channel given before the router is used once it stands`() {
        engine.setSecondChannel(42, metered = true)

        start(awgConfig(extra = """, "dualPath": "always""""))

        assertEquals(listOf(42L), router.channels)
        assertTrue(engine.statistics().secondChannelMetered)
    }

    @Test
    fun `the metered ceiling rides on every channel the router is given`() {
        start(awgConfig(extra = """, "dualPath": "always""""))

        engine.setMeteredCeiling(1_000)
        engine.setSecondChannel(42, metered = true)

        assertEquals(listOf(NO_METERED_CEILING, 1_000L, 1_000L), router.ceilings)
    }

    @Test
    fun `a router raised again is given what is left of the ceiling and the count goes on`() = runBlocking {
        start(awgConfig(extra = """, "dualPath": "always""""))
        engine.setMeteredCeiling(1_000)
        router.metered = 300

        engine.restartTunnel(builder, protect)
        router.metered = 50

        assertEquals(listOf(700L), router.ceilings)
        assertEquals(350L, engine.statistics().meteredSecondChannelBytes)
    }

    @Test
    fun `a new session counts its metered bytes from nothing`() = runBlocking {
        start(awgConfig(extra = """, "dualPath": "always""""))
        router.metered = 300
        engine.restartTunnel(builder, protect)
        engine.stop()

        start(awgConfig(extra = """, "dualPath": "always""""))
        router.metered = 20

        assertEquals(20L, engine.statistics().meteredSecondChannelBytes)
    }

    @Test
    fun `only the running router tells that the budget is spent`() = runBlocking {
        var told = 0
        engine.inputs.meteredBudgetSpent = { told++ }
        start(awgConfig(extra = """, "dualPath": "always""""))
        val lowered = checkNotNull(router.budget)

        engine.restartTunnel(builder, protect)
        lowered.spent()
        checkNotNull(router.budget).spent()

        assertEquals(1, told)
    }

    @Test
    fun `the router binds a socket to the channel it names`() {
        val asked = mutableListOf<Pair<Int, Long>>()
        engine.inputs.bindToSecondChannel = { descriptor, channel -> asked += descriptor to channel; channel == 42L }
        start()

        assertFalse(router.bind(7, 41))
        assertTrue(router.bind(8, 42))
        assertEquals(listOf(7 to 41L, 8 to 42L), asked)
    }

    @Test
    fun `a channel carrying the session reads as used`() {
        start(awgConfig(extra = """, "dualPath": "always""""))
        router.channelCount = 2
        router.secondChannel = 42
        engine.inputs.secondChannel = SecondChannelState.OFFERED

        val sample = engine.statistics()

        assertEquals(2, sample.channels)
        assertEquals("using", sample.secondChannel)
        assertEquals(42L, sample.secondChannelLink)
        assertEquals(2, engine.channelsInUse)

        router.noPathTo = 6
        assertEquals("noPathIpv6", engine.statistics().secondChannel)
    }

    @Test
    fun `a band of ports reaches the router after the raise, and a band of one port is no plan`() {
        start(awgConfig(extra = """, "portHopping": {"from": 40000, "to": "40100", "minPeriod": 60, "maxPeriod": 120, "settleFor": 10}"""))
        assertEquals(listOf(listOf(40000, 40100, 60, 120, 10)), router.hops)
        engine.stop()

        start(awgConfig(extra = """, "portHopping": {"from": 40000, "to": 40000, "minPeriod": 60}"""))
        assertEquals(listOf(listOf(0, 0, 0, 0, 0)), router.hops)
    }

    @Test
    fun `the same band in a live change leaves the router alone, another one reaches it`() = runBlocking {
        val band = """, "portHopping": {"from": 40000, "to": 40100}"""
        start(awgConfig(extra = band))

        assertTrue(engine.applyConfig(awgConfig(extra = band + """, "sessionConfigDigest": "b""""), { builder }, protect).applied)
        assertEquals(1, router.hops.size)

        assertTrue(engine.applyConfig(awgConfig(extra = """, "portHopping": {"from": 40000, "to": 40200}"""), { builder }, protect).applied)
        assertEquals(listOf(40000, 40200, 0, 0, 0), router.hops.last())
        assertEquals(1, routers.size)
    }

    @Test
    fun `cover without targets goes to the config's resolvers`() {
        start(awgConfig(extra = """, "trafficCover": {"mode": "quiet", "targets": []}""").put("dns1", "10.8.1.1"))

        assertEquals(listOf("quiet 10.8.1.1"), router.covers)
    }

    @Test
    fun `cover with targets goes to them in order`() {
        start(awgConfig(extra = """, "trafficCover": {"mode": "steady", "targets": ["10.8.1.1", "10.8.1.53"]}"""))

        assertEquals(listOf("steady 10.8.1.1,10.8.1.53"), router.covers)
    }

    @Test
    fun `the service's band and cover replace what the session holds`() {
        start()

        engine.setHopBand(HopBand(40000, 40000, 1, 2, 3))
        engine.setTrafficCover(TrafficCover("quiet", 1, 2, 3, 4, 5, "10.8.1.1"))

        assertEquals(listOf(0, 0, 0, 0, 0), router.hops.last())
        assertEquals("quiet 10.8.1.1", router.covers.last())
    }

    @Test
    fun `a re-raise runs the band and cover the service gave since the start`() = runBlocking {
        start(awgConfig(extra = """, "portHopping": {"from": 40000, "to": 40100}"""))
        engine.setHopBand(HopBand(50000, 50100, 1, 2, 3))
        engine.setTrafficCover(TrafficCover("quiet", 1, 2, 3, 4, 5, "10.8.1.1"))

        engine.restartTunnel(builder, protect)

        assertEquals(listOf(listOf(50000, 50100, 1, 2, 3)), router.hops)
        assertEquals(listOf("quiet 10.8.1.1"), router.covers)
    }

    @Test
    fun `the post-quantum peer is named after the raise, and again on a re-raise`() = runBlocking {
        start(awgConfig(extra = """, "pqPsk": {"address": "10.8.1.1", "port": "9000"}"""))
        assertTrue(router.calls.indexOf("post-quantum 10.8.1.1 9000") > router.calls.indexOf("start 42"))

        engine.restartTunnel(builder, protect)

        assertTrue("post-quantum 10.8.1.1 9000" in router.calls)
    }

    @Test
    fun `no address or no port is no post-quantum peer`() {
        start(awgConfig(extra = """, "pqPsk": {"address": "", "port": 9000}"""))

        assertTrue(router.calls.none { it.startsWith("post-quantum") })
    }

    @Test
    fun `the path is measured on both places of the server and the resolvers`() = runBlocking {
        start()
        router.measured = 1380

        assertEquals(1380, engine.pathNarrowerThanInterface())
        assertEquals(listOf("10.8.1.0,10.8.1.1,1.1.1.1"), router.measuredTargets)
    }

    @Test
    fun `the first client of a server measures on the server and not on itself`() = runBlocking {
        start(awgConfig(data = serverData(clientIp = "10.8.1.1")))
        router.measured = 1380

        engine.pathNarrowerThanInterface()

        assertEquals(listOf("10.8.1.0,1.1.1.1"), router.measuredTargets)
    }

    @Test
    fun `a path nobody answers drops to the safe size`() = runBlocking {
        start()

        assertEquals(1420, engine.interfaceMtu)
        assertEquals(1280, engine.pathNarrowerThanInterface())
    }

    @Test
    fun `an interface at the least size of IPv6 is not measured, at the same size without IPv6 it is`() = runBlocking {
        engine.inputs.linkMtu = 1300
        start(awgConfig(data = serverData(clientIp = "10.8.1.2, fd42::2")))
        assertEquals(1280, engine.interfaceMtu)

        assertEquals(0, engine.pathNarrowerThanInterface())
        assertTrue(router.measuredTargets.isEmpty())

        engine.stop()
        engine.inputs.linkMtu = 1340
        start()
        assertEquals(1280, engine.interfaceMtu)
        router.measured = 1200
        assertEquals(1200, engine.pathNarrowerThanInterface())
    }

    @Test
    fun `a manual size is not measured`() = runBlocking {
        start(awgConfig(data = serverData(extra = """, "mtu": "1400"""")))

        assertEquals(0, engine.pathNarrowerThanInterface())
        assertTrue(router.measuredTargets.isEmpty())
    }

    @Test
    fun `a measured path is measured again when asked, as after a change of network`() = runBlocking {
        start()
        engine.inputs.pathMtu = 1300
        router.measured = 1240

        assertEquals(1240, engine.pathNarrowerThanInterface())
    }

    @Test
    fun `a stopped measurement tells the router`() {
        start()

        engine.stopMeasuring()

        assertTrue("stop measuring" in router.calls)
    }

    private fun wireGuardEntry(mtu: String = "") = """, "clientEntry": {"protocol": "wireguard", "wireguard_config_data": ${
        serverData(extra = if (mtu.isEmpty()) "" else """, "mtu": "$mtu"""", clientIp = "10.9.0.2", host = "entry.example")
    }}"""

    private fun resolvingEntryAs(entry: () -> InetAddress) {
        engine.serverOf = { if (it == "entry.example") entry() else server }
    }

    @Test
    fun `a re-raise resolves the first hop again with the server`() = runBlocking {
        resolvingEntryAs { parseAddress("198.51.100.20") }
        start(awgConfig(extra = wireGuardEntry()))
        server = parseAddress("203.0.113.11")
        resolvingEntryAs { parseAddress("198.51.100.21") }

        engine.restartTunnel(builder, protect)

        assertTrue("endpoint=198.51.100.21:51820\n" in router.entries.last())
        assertTrue("endpoint=203.0.113.11:51820\n" in started().configuration)
    }

    @Test
    fun `a re-raise where the first hop's name does not resolve keeps its last address`() = runBlocking {
        resolvingEntryAs { parseAddress("198.51.100.20") }
        start(awgConfig(extra = wireGuardEntry()))
        server = parseAddress("203.0.113.11")
        resolvingEntryAs { throw UnknownHostException("nothing answered") }

        engine.restartTunnel(builder, protect)

        assertTrue("endpoint=198.51.100.20:51820\n" in router.entries.last())
        assertTrue("endpoint=203.0.113.11:51820\n" in started().configuration)
    }

    @Test
    fun `a first hop without its own size narrows the interface and runs at the whole size`() {
        start(awgConfig(extra = wireGuardEntry()))

        assertEquals(1360, started().mtu)
        assertEquals(1360, builder.mtu)
        assertTrue("entries 10.9.0.2/32 1420" in router.calls)
    }

    @Test
    fun `a path measured inside a first hop is the interface's size after every re-raise`() = runBlocking {
        start(awgConfig(extra = wireGuardEntry()))
        router.measured = 1312
        engine.inputs.pathMtu = engine.pathNarrowerThanInterface()

        for (round in 1..2) {
            engine.restartTunnel(builder, protect)
            assertEquals(1312, engine.interfaceMtu)
        }
        router.measured = 1312
        assertEquals(0, engine.pathNarrowerThanInterface())
    }

    @Test
    fun `a path measured inside a first hop gives its own layer back`() = runBlocking {
        start(awgConfig(extra = wireGuardEntry()))
        router.measured = 1312

        assertEquals(1372, engine.pathNarrowerThanInterface())
    }

    @Test
    fun `a silent path inside a first hop drops the interface to the safe size and no lower`() = runBlocking {
        start(awgConfig(extra = wireGuardEntry()))

        engine.inputs.pathMtu = engine.pathNarrowerThanInterface()
        engine.restartTunnel(builder, protect)

        assertEquals(1280, engine.interfaceMtu)
        assertEquals(0, engine.pathNarrowerThanInterface())
    }

    @Test
    fun `a first hop with its own size narrows the interface below it`() {
        start(awgConfig(extra = wireGuardEntry("1380")))

        assertEquals(1320, started().mtu)
        assertTrue("entries 10.9.0.2/32 1380" in router.calls)
    }

    /** [entry] reached through [before], both as the text after a comma. */
    private fun behind(entry: String, before: String) = entry.dropLast(1) + before + "}"

    @Test
    fun `every server of a chain is named to the router, each inside the one before`() {
        start(awgConfig(extra = behind(wireGuardEntry(), wireGuardEntry().replace("10.9.0.2", "10.7.0.2"))))

        assertTrue("entries 10.7.0.2/32 1420 10.9.0.2/32 1360" in router.calls)
        assertEquals(1300, started().mtu)
    }

    @Test
    fun `a path measured inside a chain gives the layer of each server back`() = runBlocking {
        start(awgConfig(extra = behind(wireGuardEntry(), wireGuardEntry())))
        router.measured = 1252

        assertEquals(1372, engine.pathNarrowerThanInterface())
    }

    @Test
    fun `the servers before a core go to its door, those after it to the router`() {
        val guarded = wireGuardEntry().replace("\"protocol\": \"wireguard\"", "\"protocol\": \"wireguard\", \"door\": {\"port\": 10900, \"user\": \"u\", \"password\": \"p\"}")
        start(awgConfig(extra = behind(wireGuardEntry(), behind(xrayEntry, guarded.replace("10.9.0.2", "10.7.0.2")))))

        assertTrue("entries 10.9.0.2/32 1420" in router.calls)
        assertEquals(listOf("10.7.0.2/32"), door.beneath.map { it.addresses })
        assertEquals(10900, door.beneath.single().door?.port)
    }

    @Test
    fun `what leaves from a server of the chain is named with it`() {
        val keeping = wireGuardEntry().replace("\"protocol\": \"wireguard\"", "\"protocol\": \"wireguard\", \"stayRanges\": \"packed\"")
        start(awgConfig(extra = keeping))

        assertTrue("entries 10.9.0.2/32 1420 keeps packed" in router.calls)
    }

    private val xrayEntry = """, "clientEntry": {"protocol": "xray", "xray_config_data": {"config": "{}"},
        "door": {"port": 10808, "user": "u", "password": "p"}}"""

    @Test
    fun `an XRay first hop's core is up before the router starts and goes down with the session`() {
        start(awgConfig(extra = xrayEntry))

        assertTrue(events.indexOf("door open {}") < events.indexOf("router 1 start 42"))
        assertTrue("door 127.0.0.1:10808 u p" in router.calls)
        assertTrue(door.open)

        engine.stop()

        assertFalse(door.open)
    }

    @Test
    fun `an XRay first hop that does not open leaves the descriptor with the interface and the router unstarted`() {
        door.failure = RaiseException("The XRay entry did not start: no core")

        try {
            start(awgConfig(extra = xrayEntry))
            fail("started")
        } catch (e: RaiseException) {
            assertEquals("The router did not start: The XRay entry did not start: no core", e.message)
        }

        assertFalse(builder.descriptors.single().detached)
        assertTrue(router.calls.none { it.startsWith("start") })
        assertTrue(router.stopped)
    }

    @Test
    fun `a re-raise stops the old door core before the new one opens`() = runBlocking {
        start(awgConfig(extra = xrayEntry))
        events.clear()

        engine.restartTunnel(builder, protect)

        assertEquals(listOf("door close", "door open {}"), events.filter { it.startsWith("door") })
        assertTrue(door.open)
    }

    @Test
    fun `new rules without a name rule are taken by the router as they are`() = runBlocking {
        start()
        val next = awgConfig(extra = """, "domainRules": [{"kind": "ip", "value": "10.0.0.0/8", "direction": "bypass"}]""")

        assertTrue(engine.applyConfig(next, { builder }, protect).applied)

        assertEquals(1, router.policies.size)
        assertEquals(1, builder.established)
        assertEquals(1, routers.size)
    }

    @Test
    fun `rules the router refuses leave the session as it was`() = runBlocking {
        start()
        router.policyTaken = false
        val next = awgConfig(extra = """, "domainRules": [{"kind": "ip", "value": "10.0.0.0/8", "direction": "bypass"}]""")

        assertFalse(engine.applyConfig(next, { builder }, protect).applied)
        assertEquals(1, routers.size)
        assertFalse(router.stopped)
    }

    @Test
    fun `a name rule rebuilds the interface for the session's own resolver`() = runBlocking {
        start()
        val next = awgConfig(extra = """, "domainRules": [{"kind": "domain", "value": "example.org", "direction": "bypass"}]""")

        assertTrue(engine.applyConfig(next, { builder }, protect).applied)

        assertEquals(2, builder.established)
        assertEquals(2, routers.size)
        assertEquals("198.18.0.53", started().resolverAddresses)
        assertEquals(listOf(parseAddress("198.18.0.53")), builder.resolvers.takeLast(1))
    }

    @Test
    fun `a key outside the live ones is refused and the session stays`() = runBlocking {
        start()

        assertFalse(engine.applyConfig(awgConfig(extra = """, "protocolVersion": 3"""), { builder }, protect).applied)
        assertFalse(router.stopped)
    }

    @Test
    fun `another server with a first hop is refused`() = runBlocking {
        start(awgConfig(extra = wireGuardEntry()))
        val moved = awgConfig(extra = wireGuardEntry()).put("hostName", "other.example")

        assertFalse(engine.applyConfig(moved, { builder }, protect).applied)
        assertEquals(1, routers.size)
    }

    @Test
    fun `another server without one rebuilds the session on it`() = runBlocking {
        start()
        server = parseAddress("203.0.113.20")

        assertTrue(engine.applyConfig(awgConfig().put("hostName", "other.example"), { builder }, protect).applied)

        assertTrue("endpoint=203.0.113.20:51820\n" in started().configuration)
        assertTrue(routers[0].stopped)
    }

    @Test
    fun `a refused rebuild for new apps leaves the old session and is tried again whole`() = runBlocking {
        start()
        val resolvers = engine.ownResolvers
        val mtu = engine.interfaceMtu
        val apps = awgConfig(extra = """, "appSplitTunnelType": 2, "splitTunnelApps": ["org.example.bank"]""")
        builder.consent = false

        for (attempt in 1..2) {
            try {
                engine.applyConfig(apps, { builder }, protect)
                fail("changed")
            } catch (e: RaiseException) {
                assertFalse(routers[0].stopped)
            }
            assertEquals(resolvers, engine.ownResolvers)
            assertEquals(mtu, engine.interfaceMtu)
        }
        assertEquals(3, routers.size)

        builder.consent = true
        assertTrue(engine.applyConfig(apps, { builder }, protect).applied)
        assertEquals(4, routers.size)
    }

    @Test
    fun `a port takes no change of server`() = runBlocking {
        engine.inputs.proxyProfile = { ProxyProfile("127.0.0.1", 1080, "u", "p") }
        engine.startProxy(awgConfig(), protect)

        assertFalse(engine.applyConfig(awgConfig().put("hostName", "other.example"), { builder }, protect).applied)
    }

    @Test
    fun `nothing running takes no change`() = runBlocking {
        assertFalse(engine.applyConfig(awgConfig(), { builder }, protect).applied)
    }

    @Test
    fun `a rebuild raises the parsed config on a new interface without a lookup`() = runBlocking {
        start()
        engine.serverOf = { fail("looked up"); server }

        assertTrue(engine.rebuildInterface(builder, protect))

        assertEquals(2, builder.established)
        assertTrue(routers[0].stopped)
    }

    @Test
    fun `a rebuild that fails once the old router is down is a tunnel error and a stop`() = runBlocking {
        start()
        shapeRouter = { it.startFailure = IllegalStateException("no") }

        assertFalse(engine.rebuildInterface(builder, protect))

        assertEquals(listOf(ErrorCode.TUNNEL_ERROR), errors)
        assertEquals(TunnelState.DISCONNECTED, state.value)
    }

    @Test
    fun `questions without a router are not known`() {
        assertNull(engine.explainRoute("example.org", listOf("203.0.113.7")))
        assertNull(engine.resolverAnswers("1.1.1.1"))
        assertNull(engine.checkResolver("1.1.1.1", "tls"))
        assertNull(engine.askThroughTunnel("example.org", "1.1.1.1"))
        assertNull(engine.recentNames())
        assertEquals(-1, engine.proxyClients)
        assertEquals(1, engine.channelsInUse)
    }

    @Test
    fun `questions reach the router with canonical addresses`() {
        start()

        assertEquals(
            """{"name": "example.org", "addresses": "203.0.113.7,2001:db8::7"}""",
            engine.explainRoute("example.org", listOf("203.0.113.7", "2001:DB8:0::7"))
        )
        assertEquals(true, engine.resolverAnswers("2606:4700:4700:0:0:0:0:1111"))
        assertEquals("{}", engine.askThroughTunnel("example.org", "1.1.1.1"))
        assertEquals("{}", engine.checkResolver("2606:4700:4700:0:0:0:0:1111", "https"))
        assertTrue("resolver 2606:4700:4700::1111 4000" in router.calls)
        assertTrue("check 2606:4700:4700::1111 https 4000" in router.calls)
        assertTrue("lookup example.org 1.1.1.1 4000" in router.calls)
    }

    @Test
    fun `recent names come as a list without empty lines, and a refusal is not known`() {
        start()

        assertEquals(listOf("blocked.example", "also.example"), engine.recentNames())

        router.namesFail = true
        assertNull(engine.recentNames())
    }

    @Test
    fun `wake, a new socket and a fresh reading reach the router`() {
        start()

        engine.wakeAfterSleep()
        engine.rebindSocket()
        engine.refreshBypassReach()

        assertTrue(router.calls.containsAll(listOf("wake", "raise again", "refresh reach")))
    }

    @Test
    fun `a snapshot carries the router's counters and what the engine knows`() {
        start(awgConfig(extra = """, "appSplitTunnelType": 2, "splitTunnelApps": ["org.example.bank"]"""))

        val sample = engine.statistics()

        assertEquals(4096, sample.rxBytes)
        assertEquals(3, sample.hops)
        assertEquals(1, sample.channels)
        assertEquals(1420, sample.interfaceMtu)
        assertEquals("active", sample.strictSplit)
        assertNotNull(router.guard)
    }

    @Test
    fun `a strict split asks the router's owner about every flow`() {
        start(awgConfig(extra = """, "appSplitTunnelType": 2, "splitTunnelApps": ["org.example.bank"]"""))

        val owner = router.guard
        assertNotNull(owner)
        assertTrue(checkNotNull(owner).strict())
        assertTrue(router.calls.indexOf("owner") < router.calls.indexOf("start 42"))
    }

    @Test
    fun `the router holds a blocked app to the local network and refuses it elsewhere`() {
        start(awgConfig(extra = """, "blockedApps": ["org.example.game"]"""))
        val owner = checkNotNull(router.guard)
        val uid = checkNotNull(context.getSystemService(ConnectivityManager::class.java)).getConnectionOwnerUid(
            OsConstants.IPPROTO_TCP,
            InetSocketAddress(InetAddress.getByName("10.8.1.2"), 40000),
            InetSocketAddress(InetAddress.getByName("192.168.1.1"), 443),
        )
        shadowOf(context.packageManager).setPackagesForUid(uid, "org.example.game")

        assertEquals(Awgrouter.OwnerAdmittedLocally, owner.admit("tcp", "10.8.1.2", 40000, "192.168.1.1", 443, true))
        assertEquals(Awgrouter.OwnerRefused, owner.admit("tcp", "10.8.1.2", 40000, "198.51.100.7", 443, false))
        shadowOf(context.packageManager).setPackagesForUid(uid, "org.example.browser")
        assertEquals(Awgrouter.OwnerAdmitted, owner.admit("tcp", "10.8.1.2", 40000, "192.168.1.1", 443, true))
    }

    @Test
    fun `the connected networks reach the running router`() {
        start(awgConfig(extra = """, "bypassLocalNetwork": true, "connectedLocalNetworks": ["192.168.0.0/16"],
            "splitTunnelType": 2, "splitTunnelSites": []"""))

        engine.setUnderlayAddresses(listOf(Subnet.parse("192.168.1.23/24")))

        assertEquals("connected 192.168.1.0/24", router.calls.last { it.startsWith("connected") })
    }

    @Test
    fun `the resolvers of the network reach the router before it starts and on every network after`() {
        val home = listOf(parseAddress("192.168.1.1"))
        engine.setUnderlayResolvers(home)
        start(awgConfig())
        assertTrue(router.calls.indexOf("resolvers 192.168.1.1") in 0 until router.calls.indexOf("start 42"))

        engine.setUnderlayResolvers(home)

        assertEquals(2, router.calls.count { it == "resolvers 192.168.1.1" })
    }

    @Test
    fun `each start initializes the library again`() {
        engine.initialize(context, state) { }

        assertEquals(2, loads)
    }

    @Test
    fun `an AmneziaWG session reads its own data`() {
        val awg = engineFor(WireGuardFamily.AWG)
        val data = serverData(
            extra = """, "Jc": 4, "Jmin": 40, "Jmax": 70, "S1": 20, "S2": 30, "H1": "1", "H2": "2", "H3": "3", "H4": "4""""
        )

        runBlocking { awg.startTunnel(JSONObject("""{"protocol": "awg", "dns1": "1.1.1.1", "awg_config_data": $data}"""), builder, protect) }

        assertTrue("jc=4\n" in started().configuration)
    }

    private fun verdictOn(app: String): String =
        JSONObject(checkNotNull(engine.explainRoute("example.org", emptyList(), app))).getJSONObject("app").getString("verdict")

    @Test
    fun `a pause that came with a refused change does not outlive it`() = runBlocking {
        val blocked = """, "blockedApps": ["org.example.game"]"""
        start(awgConfig(extra = blocked))
        val next = awgConfig(
            extra = """$blocked, "appSplitTunnelType": 2, "splitTunnelApps": ["org.example.bank"],
                "blockedAppsUntil": {"org.example.game": ${System.currentTimeMillis() + 60_000}}"""
        )
        builder.consent = false

        assertTrue(runCatching { engine.applyConfig(next, { builder }, protect) }.isFailure)
        assertEquals("blocked", verdictOn("org.example.game"))

        builder.consent = true
        assertTrue(engine.applyConfig(next, { builder }, protect).applied)
        assertEquals("rules", verdictOn("org.example.game"))
    }

    @Test
    fun `another server is sized by the link again, and a refused one leaves the measured size`() = runBlocking {
        start()
        engine.inputs.pathMtu = 1392
        engine.restartTunnel(builder, protect)
        val other = awgConfig().put("hostName", "other.example")
        builder.consent = false

        assertTrue(runCatching { engine.applyConfig(other, { builder }, protect) }.isFailure)
        assertEquals(1392, engine.inputs.pathMtu)
        assertEquals(1392, engine.interfaceMtu)

        builder.consent = true
        assertTrue(engine.applyConfig(other, { builder }, protect).applied)
        assertEquals(1420, builder.mtu)
        assertFalse(engine.pathMeasured)
    }

    @Test
    fun `another server overtaken by a re-raise leaves the measured size to the session that runs`() = runBlocking {
        start()
        engine.inputs.pathMtu = 1392
        var overtaken = false
        engine.serverOf = {
            if (!overtaken) {
                overtaken = true
                runBlocking { engine.restartTunnel(builder, protect) }
            }
            server
        }

        assertFalse(engine.applyConfig(awgConfig().put("hostName", "other.example"), { builder }, protect).applied)

        assertEquals(1392, builder.mtu)
        assertEquals(1392, engine.inputs.pathMtu)
        assertFalse(router.stopped)
    }

    @Test
    fun `the path to a server that has not answered yet is measured once it does`() = runBlocking {
        start()
        router.handshake = SILENT
        router.measured = 1300
        pauses.clear()
        pauseHook = {
            assertTrue(router.measuredTargets.isEmpty())
            if (pauses.size == 3) router.handshake = 1L
        }

        assertEquals(1300, engine.pathNarrowerThanInterface())
        assertEquals(listOf(1_000L, 1_000L, 1_000L), pauses)
    }

    @Test
    fun `an XRay first hop is named to its core by an address found past the tunnel, anew at each raise`() = runBlocking {
        val asked = java.util.concurrent.CopyOnWriteArrayList<String>()
        engine.serverOf = { asked += it; server }
        val document = """{"outbounds": [{"protocol": "vless", "settings": {"address": "entry.example", "port": 443},
            "streamSettings": {"network": "tcp", "security": "tls"}}]}"""
        start(
            awgConfig(
                extra = """, "clientEntry": {"protocol": "xray", "hostName": "entry.example",
                    "xray_config_data": {"config": ${JSONObject.quote(document)}},
                    "door": {"port": 10808, "user": "u", "password": "p"}}"""
            )
        )
        fun opened() = JSONObject(events.last { it.startsWith("door open") }.removePrefix("door open "))
            .getJSONArray("outbounds").getJSONObject(0)

        assertTrue("entry.example" in asked)
        assertEquals("203.0.113.10", opened().getJSONObject("settings").getString("address"))
        assertEquals("entry.example", opened().getJSONObject("streamSettings").getJSONObject("tlsSettings").getString("serverName"))

        server = parseAddress("203.0.113.20")
        engine.restartTunnel(builder, protect)
        assertEquals("203.0.113.20", opened().getJSONObject("settings").getString("address"))

        engine.serverOf = { throw UnknownHostException("nothing answered") }
        engine.restartTunnel(builder, protect)
        assertEquals("203.0.113.20", opened().getJSONObject("settings").getString("address"))
    }
}
