package io.verqis.client.protocol

import android.content.Context
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInfo
import android.net.Network
import android.os.ParcelFileDescriptor
import android.system.OsConstants
import io.verqis.client.util.Log
import io.verqis.client.util.SecondChannelState
import io.verqis.client.util.Subnet
import io.verqis.client.util.parseAddress
import java.io.File
import java.net.UnknownHostException
import io.verqis.client.util.NetworkFingerprint
import io.verqis.client.util.NetworkTransport
import kotlin.coroutines.cancellation.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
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
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowBuild
import org.robolectric.shadows.ShadowLog
import org.robolectric.shadows.ShadowNetwork

@RunWith(RobolectricTestRunner::class)
class TunnelEngineTest {

    private val context: Context = RuntimeEnvironment.getApplication()
    private val state = SessionState(TunnelState.CONNECTING)
    private val errors = mutableListOf<Pair<String, ErrorCode>>()
    private val engine = FakeEngine()

    @Before
    fun setUp() {
        engine.bytes = 1
        engine.initialize(context, state) { errors += it.message to it.code }
        engine.activeLinkMtu = { 0 }
        ShadowLog.clear()
    }

    private fun routedSpec(mtu: Int = 0, packetCost: Int = DEFAULT_PACKET_COST, vararg addresses: String = arrayOf("10.8.0.2/32")) =
        InterfaceSpec.Builder(blocking = true, mtu = mtu)
            .apply {
                addresses.forEach { addAddress(subnet(it)) }
                this.packetCost = packetCost
            }
            .globalRoutes()

    private fun configured(spec: InterfaceSpec) = RecordingBuilder().also { engine.configure(it, spec) }

    @Test
    fun `the engine's own resolvers replace the config's, each with a route`() {
        engine.resolvers = listOf(parseAddress("198.18.0.53"))
        val spec = routedSpec().resolversFrom(JSONObject("""{"dns1": "1.1.1.1"}""")).build()

        val builder = configured(spec)

        assertEquals(listOf(parseAddress("198.18.0.53")), builder.resolvers)
        assertTrue(subnet("198.18.0.53/32") in builder.routes)
        assertEquals(listOf(parseAddress("1.1.1.1")), spec.resolvers)
    }

    @Test
    fun `the config's resolvers are routed on Samsung only`() {
        val spec = routedSpec().resolversFrom(JSONObject("""{"dns1": "1.1.1.1"}""")).build()

        ShadowBuild.setBrand("samsung")
        val samsung = configured(spec)
        ShadowBuild.setBrand("google")
        val google = configured(spec)

        assertEquals(listOf(parseAddress("1.1.1.1")), samsung.resolvers)
        assertTrue(subnet("1.1.1.1/32") in samsung.routes)
        assertEquals(listOf(parseAddress("1.1.1.1")), google.resolvers)
        assertFalse(subnet("1.1.1.1/32") in google.routes)
    }

    @Test
    fun `an app no longer installed is skipped with a warning`() {
        val spec = routedSpec().includeApp("com.removed.app").includeApp("org.example.browser").build()
        val builder = RecordingBuilder(installed = setOf("org.example.browser"))

        engine.configure(builder, spec)
        Log.flush()

        assertEquals(listOf("org.example.browser"), builder.allowed)
        val warnings = ShadowLog.getLogsForTag("InterfaceBuilder")
        assertTrue(warnings.any { it.type == android.util.Log.WARN })
        assertTrue(warnings.none { "com.removed.app" in it.msg })
    }

    @Test
    fun `an app skipped by the interface outdates it once installed`() {
        val spec = routedSpec().excludeApp("org.example.bank").build()

        engine.configure(RecordingBuilder(installed = emptySet()), spec)
        assertTrue(engine.missesApp("org.example.bank"))
        assertFalse(engine.interfaceOutdated())

        shadowOf(RuntimeEnvironment.getApplication().packageManager).installPackage(
            PackageInfo().apply {
                packageName = "org.example.bank"
                applicationInfo = ApplicationInfo().apply { packageName = "org.example.bank" }
            }
        )
        assertTrue(engine.interfaceOutdated())

        engine.configure(RecordingBuilder(), spec)
        assertFalse(engine.missesApp("org.example.bank"))
        assertFalse(engine.interfaceOutdated())
    }

    @Test
    fun `the interface takes the families, the mode, the networks and the meter`() {
        val network = ShadowNetwork.newInstance(7)
        engine.inputs.namedNetworks = { arrayOf(network) }
        val spec = routedSpec().apply { allowBothFamilies = true }.build()

        val named = configured(spec)
        engine.inputs.namedNetworks = { null }
        val unnamed = configured(InterfaceSpec.Builder(blocking = false, mtu = 1500).addAddress(subnet("10.0.42.2/30")).globalRoutes().build())

        assertEquals(listOf(OsConstants.AF_INET, OsConstants.AF_INET6), named.families)
        assertEquals(true, named.blocking)
        assertEquals(false, unnamed.blocking)
        assertEquals(listOf(network), named.underlying.single()?.toList())
        assertEquals(listOf<Array<Network>?>(null), unnamed.underlying)
        assertEquals(false, named.metered)
        assertEquals(context.appName(), named.sessionName)
        assertEquals(listOf(subnet("10.8.0.2/32")), named.addresses)
    }

    @Test
    @Config(sdk = [28])
    fun `below Android 10 the meter is left alone`() {
        assertNull(configured(routedSpec().build()).metered)
    }

    @Test
    fun `a route with host bits reaches the system masked`() {
        val spec = routedSpec().includeSite(subnet("192.168.1.5/16")).build()

        val builder = configured(spec)

        assertEquals(listOf(subnet("192.168.0.0/16")), builder.routes)
        assertEquals(listOf(subnet("192.168.1.5/16")), spec.routes.map { it.subnet })
    }

    private fun followingSpec(): InterfaceSpec =
        routedSpec().followedNetworksFrom(
            JSONObject(
                """{"bypassLocalNetwork": true, "connectedLocalNetworks": ["192.168.0.0/16"],
                "splitTunnelType": 2, "splitTunnelSites": []}"""
            ),
            sitesForbidden = false
        ).build()

    @Test
    fun `followed networks leave on the network under the tunnel and follow it`() {
        engine.setUnderlayAddresses(listOf(subnet("192.168.1.10/24")))
        val spec = followingSpec()

        assertEquals(listOf(subnet("192.168.1.0/24")), configured(spec).exclusions)
        assertFalse(engine.localNetworksMoved())

        engine.setUnderlayAddresses(listOf(subnet("10.0.0.5/24")))
        assertTrue(engine.localNetworksMoved())

        configured(spec)
        assertFalse(engine.localNetworksMoved())
    }

    @Test
    @Config(sdk = [32])
    fun `below Android 13 followed networks are cut out of the routes`() {
        engine.setUnderlayAddresses(listOf(subnet("192.168.1.10/24")))

        val builder = configured(followingSpec())

        assertTrue(builder.exclusions.isEmpty())
        assertTrue(subnet("192.168.0.0/24") in builder.routes)
        assertFalse(subnet("0.0.0.0/0") in builder.routes)
        assertTrue(builder.routes.none { it.address == parseAddress("192.168.1.0") })
    }

    @Test
    fun `without followed networks they never move`() {
        engine.setUnderlayAddresses(listOf(subnet("192.168.1.10/24")))
        configured(routedSpec().build())

        engine.setUnderlayAddresses(listOf(subnet("10.0.0.5/24")))

        assertFalse(engine.localNetworksMoved())
    }

    @Test
    fun `an engine may answer the move itself`() {
        engine.movedOverride = true

        assertTrue(engine.localNetworksMoved())
    }

    @Test
    fun `a measured path is taken as it is`() {
        engine.inputs.pathMtu = 1360
        engine.inputs.linkMtu = 1500

        assertEquals(1360, configured(routedSpec().build()).mtu)
        assertTrue(engine.pathMeasured)
    }

    @Test
    fun `an unknown link gives the IPv6 minimum`() {
        engine.inputs.linkMtu = 0

        assertEquals(1280, configured(routedSpec().build()).mtu)
        assertFalse(engine.pathMeasured)
    }

    @Test
    fun `the link the service did not give is read from the active network`() {
        engine.activeLinkMtu = { 1500 }

        assertEquals(1420, configured(routedSpec().build()).mtu)
    }

    @Test
    fun `the size follows the link and the cost of a packet`() {
        engine.inputs.linkMtu = 1500
        assertEquals(1420, configured(routedSpec(packetCost = 60).build()).mtu)

        engine.inputs.linkMtu = 1300
        assertEquals(1240, configured(routedSpec(packetCost = 60).build()).mtu)
    }

    @Test
    fun `an IPv6 address floors the size`() {
        engine.inputs.linkMtu = 1300

        assertEquals(1280, configured(routedSpec(addresses = arrayOf("10.8.0.2/32", "fd42::2/128")).build()).mtu)
    }

    @Test
    fun `a size in the spec stands without asking the link`() {
        engine.activeLinkMtu = { fail("the link was asked"); 0 }

        assertEquals(1380, configured(routedSpec(mtu = 1380).build()).mtu)
        assertEquals(1380, engine.interfaceMtu)
        assertEquals(1380, engine.soleInterfaceMtu)
    }

    @Test
    fun `the sole link gives the size of one link`() {
        engine.inputs.linkMtu = 1300
        engine.inputs.soleLinkMtu = 1500

        assertEquals(1220, configured(routedSpec().build()).mtu)
        assertEquals(1220, engine.interfaceMtu)
        assertEquals(1420, engine.soleInterfaceMtu)
        assertEquals(1220, engine.statistics().interfaceMtu)
        assertEquals(1420, engine.statistics().soleInterfaceMtu)
    }

    @Test
    fun `a first hop without a size of its own narrows both sizes by one layer and runs at the whole one`() {
        engine.inputs.linkMtu = 1500
        val builder = RecordingBuilder()

        engine.configure(builder, routedSpec().build(), FirstHop(0, 80))

        assertEquals(1340, builder.mtu)
        assertEquals(1340, engine.interfaceMtu)
        assertEquals(1340, engine.soleInterfaceMtu)
        assertEquals(1420, engine.firstHopMtu)
    }

    @Test
    fun `a first hop with a size of its own narrows the interface below it`() {
        engine.inputs.linkMtu = 1500
        val builder = RecordingBuilder()

        engine.configure(builder, routedSpec().build(), FirstHop(1380, 80))

        assertEquals(1300, builder.mtu)
        assertEquals(1380, engine.firstHopMtu)
    }

    @Test
    fun `a manual size is narrowed for a chain too, and without a chain nothing is`() {
        engine.configure(RecordingBuilder(), routedSpec(mtu = 1400).build(), FirstHop(0, 80))
        assertEquals(1320, engine.interfaceMtu)
        assertEquals(1400, engine.firstHopMtu)

        engine.configure(RecordingBuilder(), routedSpec(mtu = 1400).build())
        assertEquals(1400, engine.interfaceMtu)
        assertEquals(0, engine.firstHopMtu)
    }

    @Test
    fun `a measured path gives one layer to a first hop, of its own size or not`() {
        engine.inputs.linkMtu = 1500
        engine.inputs.pathMtu = 1392

        engine.configure(RecordingBuilder(), routedSpec().build(), FirstHop(0, 80))
        assertEquals(1312, engine.interfaceMtu)
        assertEquals(1392, engine.firstHopMtu)

        engine.configure(RecordingBuilder(), routedSpec().build(), FirstHop(1410, 80))
        assertEquals(1312, engine.interfaceMtu)
        assertEquals(1410, engine.firstHopMtu)
    }

    @Test
    fun `a first hop leaves an interface with an IPv6 address its least size`() {
        engine.inputs.linkMtu = 1300
        val spec = routedSpec(addresses = arrayOf("10.8.0.2/32", "fd42::2/128")).build()

        engine.configure(RecordingBuilder(), spec, FirstHop(0, 80))

        assertEquals(1280, engine.interfaceMtu)
        assertEquals(1360, engine.firstHopMtu)
    }

    @Test
    fun `each server of a chain costs what its own packets do`() {
        engine.inputs.linkMtu = 1400

        engine.configure(RecordingBuilder(), routedSpec(packetCost = 60).build(), FirstHop(0, 92))
        assertEquals(1248, engine.interfaceMtu)
        assertEquals(1308, engine.firstHopMtu)

        engine.configure(RecordingBuilder(), routedSpec(packetCost = 112).build(), FirstHop(0, 60))
        assertEquals(1228, engine.interfaceMtu)
        assertEquals(1340, engine.firstHopMtu)

        engine.configure(RecordingBuilder(), routedSpec(packetCost = 112).build(), FirstHop(1300, 60))
        assertEquals(1188, engine.interfaceMtu)
        assertEquals(1300, engine.firstHopMtu)
    }

    @Test
    fun `a first hop gets what an IPv6 address inside it needs with the exit's junk`() {
        engine.inputs.linkMtu = 1400
        val spec = routedSpec(packetCost = 72, addresses = arrayOf("10.8.0.2/32", "fd42::2/128")).build()

        engine.configure(RecordingBuilder(), spec, FirstHop(0, 60))

        assertEquals(1280, engine.interfaceMtu)
        assertEquals(1352, engine.firstHopMtu)
    }

    @Test
    fun `a measured path gives the first hop's own cost, and the hop holds the exit's packets whole`() {
        engine.inputs.linkMtu = 1500
        engine.inputs.pathMtu = 1392

        engine.configure(RecordingBuilder(), routedSpec(packetCost = 112).build(), FirstHop(0, 60))
        assertEquals(1332, engine.interfaceMtu)
        assertEquals(1444, engine.firstHopMtu)

        engine.configure(RecordingBuilder(), routedSpec(packetCost = 112).build(), FirstHop(1410, 60))
        assertEquals(1298, engine.interfaceMtu)
        assertEquals(1410, engine.firstHopMtu)
    }

    @Test
    fun `each server of a longer chain is a layer less than the one carrying it`() {
        engine.inputs.linkMtu = 1500

        engine.configure(RecordingBuilder(), routedSpec(packetCost = 60).build(), FirstHop(0, 60), FirstHop(0, 72), FirstHop(0, 60))
        assertEquals(1228, engine.interfaceMtu)
        assertEquals(listOf(1420, 1348, 1288), engine.hopMtus)

        engine.configure(RecordingBuilder(), routedSpec(packetCost = 60).build(), FirstHop(0, 60), FirstHop(1300, 60))
        assertEquals(1240, engine.interfaceMtu)
        assertEquals(listOf(1420, 1300), engine.hopMtus)
    }

    @Test
    fun `every server of a chain grows for an IPv6 address inside the last`() {
        engine.inputs.linkMtu = 1500
        val spec = routedSpec(packetCost = 60, addresses = arrayOf("10.8.0.2/32", "fd42::2/128")).build()

        engine.configure(RecordingBuilder(), spec, FirstHop(0, 60), FirstHop(0, 60), FirstHop(0, 60))

        assertEquals(1280, engine.interfaceMtu)
        assertEquals(listOf(1460, 1400, 1340), engine.hopMtus)
    }

    @Test
    fun `a path measured inside a longer chain gives every server its own cost`() {
        engine.inputs.linkMtu = 1500
        engine.inputs.pathMtu = 1400

        engine.configure(RecordingBuilder(), routedSpec(packetCost = 60).build(), FirstHop(0, 60), FirstHop(0, 72))

        assertEquals(1268, engine.interfaceMtu)
        assertEquals(listOf(1400, 1328), engine.hopMtus)
    }

    @Test
    fun `a proxy session inside a first hop narrows its stack the same way`() {
        engine.inputs.linkMtu = 1500

        assertEquals(1340, engine.chooseMtuWithoutInterface(routedSpec().build(), FirstHop(0, 80)))
        assertEquals(1420, engine.firstHopMtu)
    }

    @Test
    fun `a proxy session sizes its stack without an interface`() {
        engine.inputs.linkMtu = 1400

        assertEquals(1320, engine.chooseMtuWithoutInterface(routedSpec().build()))
        assertEquals(1320, engine.interfaceMtu)
        assertEquals(1320, engine.soleInterfaceMtu)
    }

    @Test
    fun `a rebuild that never replaced the interface is rolled back whole`() {
        engine.setUnderlayAddresses(listOf(subnet("192.168.1.10/24")))
        engine.inputs.linkMtu = 1500
        configured(followingSpec())
        val previous = engine.rememberedInterface()

        engine.setUnderlayAddresses(listOf(subnet("10.0.0.5/24")))
        configured(routedSpec(mtu = 1280).followedNetworksFrom(followingConfig(), sitesForbidden = false).build())
        assertEquals(1280, engine.statistics().interfaceMtu)
        assertFalse(engine.localNetworksMoved())
        engine.restoreInterface(previous)

        assertEquals(1420, engine.statistics().interfaceMtu)
        assertTrue(engine.localNetworksMoved())
    }

    private fun followingConfig() = JSONObject(
        """{"bypassLocalNetwork": true, "connectedLocalNetworks": ["192.168.0.0/16"],
        "splitTunnelType": 2, "splitTunnelSites": []}"""
    )

    private val serverAddresses = listOf(parseAddress("2001:db8::7"), parseAddress("203.0.113.7"))

    @Test
    fun `the server's address follows the family the network carries`() {
        val network = ShadowNetwork.newInstance(3)
        engine.inputs.secureLookup = { serverAddresses }

        engine.inputs.underlayNetwork = { network }
        engine.nameLookup = FakeLookup(carriesIpv4 = true)
        assertEquals(parseAddress("203.0.113.7"), engine.resolveServer("server.example"))

        engine.nameLookup = FakeLookup(carriesIpv4 = false)
        assertEquals(parseAddress("2001:db8::7"), engine.resolveServer("server.example"))

        engine.inputs.underlayNetwork = { null }
        assertEquals(parseAddress("2001:db8::7"), engine.resolveServer("server.example"))
    }

    @Test
    fun `every address of the server comes back, the network's family first and each family in its order`() {
        val network = ShadowNetwork.newInstance(3)
        val found = listOf("2001:db8::7", "203.0.113.7", "2001:db8::8", "203.0.113.8").map(::parseAddress)
        engine.inputs.secureLookup = { found }
        engine.inputs.underlayNetwork = { network }
        engine.nameLookup = FakeLookup(carriesIpv4 = true)

        assertEquals(
            listOf("203.0.113.7", "203.0.113.8", "2001:db8::7", "2001:db8::8").map(::parseAddress),
            engine.resolveServerAddresses("server.example")
        )

        engine.inputs.underlayNetwork = { null }
        assertEquals(
            listOf("2001:db8::7", "2001:db8::8", "203.0.113.7", "203.0.113.8").map(::parseAddress),
            engine.resolveServerAddresses("server.example")
        )
    }

    @Test
    fun `a cancelled lookup is not taken for a failed one`() {
        engine.inputs.secureLookup = { throw CancellationException("stopped") }

        try {
            engine.resolveServerAddresses("server.example")
            fail("resolved")
        } catch (e: CancellationException) {
            assertEquals("stopped", e.message)
        }
    }

    @Test
    fun `a failed encrypted lookup asks the network under the tunnel`() {
        val network = ShadowNetwork.newInstance(3)
        val lookup = FakeLookup(onNetwork = listOf(parseAddress("203.0.113.7")))
        engine.nameLookup = lookup
        engine.inputs.underlayNetwork = { network }
        engine.inputs.secureLookup = { throw IllegalStateException("no resolver answered") }

        assertEquals(parseAddress("203.0.113.7"), engine.resolveServer("server.example"))
        Log.flush()

        assertEquals(listOf("network"), lookup.asked)
        val warning = ShadowLog.getLogsForTag("TunnelEngine").single { it.type == android.util.Log.WARN }
        assertTrue("IllegalStateException" in warning.msg)
        assertFalse("server.example" in warning.msg)
    }

    @Test
    fun `without a network the system is asked, and a name found nowhere is its own failure`() {
        val lookup = FakeLookup()
        engine.nameLookup = lookup

        try {
            engine.resolveServer("server.example")
            fail("resolved")
        } catch (e: UnknownHostException) {
            assertEquals(listOf("system"), lookup.asked)
            assertFalse("server.example" in e.message.orEmpty())
            assertEquals(ErrorCode.SERVER_UNRESOLVED, ErrorCode.of(e))
        }
    }

    @Test
    fun `an encrypted answer is used as it is`() {
        val lookup = FakeLookup(bySystem = listOf(parseAddress("198.51.100.1")))
        engine.nameLookup = lookup
        engine.inputs.secureLookup = { listOf(parseAddress("203.0.113.7")) }

        assertEquals(parseAddress("203.0.113.7"), engine.resolveServer("server.example"))
        assertTrue(lookup.asked.isEmpty())
    }

    @Test
    fun `addresses under the tunnel reach only an initialized engine, and only when new`() {
        val fresh = FakeEngine()
        fresh.setUnderlayAddresses(listOf(subnet("192.168.1.10/24")))
        assertEquals(0, fresh.connectedChanges)

        fresh.initialize(context, SessionState()) { }
        fresh.setUnderlayAddresses(listOf(subnet("192.168.1.10/24")))
        assertEquals(0, fresh.connectedChanges)

        fresh.setUnderlayAddresses(listOf(subnet("10.0.0.5/24")))
        assertEquals(1, fresh.connectedChanges)
        assertEquals(setOf(subnet("10.0.0.0/24")), fresh.underlaySubnets)
    }

    @Test
    fun `the connected networks reach the engine as lines`() {
        engine.setUnderlayAddresses(listOf(subnet("192.168.1.10/24"), subnet("fe80::1/64"), subnet("127.0.0.1/8")))
        val gateway = FollowedNetworks.of(
            JSONObject("""{"bypassLocalNetwork": true, "localNetworkRoutes": [{"network": "10.20.0.0/16"}]}""")
        )

        assertEquals("192.168.1.0/24", engine.connectedNetworksText(null))
        assertEquals("192.168.1.0/24\n10.20.0.0/16", engine.connectedNetworksText(gateway))
    }

    @Test
    fun `nothing under the tunnel matches nothing`() {
        assertEquals("", engine.connectedNetworksText(null))
    }

    @Test
    fun `the inputs default to refusing and knowing nothing`() {
        val inputs = FakeEngine().inputs

        assertFalse(inputs.bindToSecondChannel(7, 42))
        assertEquals(0, inputs.linkMtu)
        assertEquals(0, inputs.soleLinkMtu)
        assertEquals(SecondChannelState.OFF, inputs.secondChannel)
        assertNull(inputs.underlayNetwork())
        assertTrue(inputs.secureLookup("server.example").isEmpty())
        assertNull(inputs.namedNetworks())
        assertEquals(0, inputs.pathMtu)
        try {
            val _ = inputs.proxyProfile(JSONObject("{}"))
            fail("a profile")
        } catch (e: RaiseException) {
            assertEquals(ErrorCode.TUNNEL_ERROR, ErrorCode.of(e))
        }
    }

    @Test
    fun `the engine reads the resolvers it was given before the start`() = runBlocking {
        engine.inputs.underlayResolvers = listOf(parseAddress("192.168.1.1"))

        engine.startTunnel(JSONObject("{}"), RecordingBuilder()) { true }

        assertEquals(listOf(parseAddress("192.168.1.1")), engine.resolversSeenAtStart)
        assertEquals(TunnelState.CONNECTED, engine.cell.value)
    }

    @Test
    fun `a second initialization replaces what the first gave`() {
        val fresh = FakeEngine()
        val firstErrors = mutableListOf<ErrorCode>()
        val secondErrors = mutableListOf<ErrorCode>()
        val second = SessionState(TunnelState.CONNECTING)
        assertFalse(fresh.isInitialized)

        fresh.initialize(context, SessionState()) { firstErrors += it.code }
        fresh.initialize(context, second) { secondErrors += it.code }
        fresh.fail("lost", ErrorCode.HANDSHAKE_TIMEOUT)

        assertTrue(fresh.isInitialized)
        assertEquals(2, fresh.initializations)
        assertSame(second, fresh.cell)
        assertTrue(firstErrors.isEmpty())
        assertEquals(listOf(ErrorCode.HANDSHAKE_TIMEOUT), secondErrors)
    }

    /** Robolectric's descriptors cannot be detached, this one hands out a number and notes its closing. */
    private class Descriptor(wrapped: ParcelFileDescriptor) : ParcelFileDescriptor(wrapped) {
        var closed = false

        override fun detachFd(): Int = 42

        override fun close() {
            closed = true
            super.close()
        }
    }

    private val descriptor = Descriptor(
        ParcelFileDescriptor.open(
            File.createTempFile("interface", ".fd").apply { deleteOnExit() },
            ParcelFileDescriptor.MODE_READ_ONLY
        )
    )

    @Test
    fun `an interface the system refused leaves the old session running`() {
        var lowered = false

        try {
            engine.handOff(RecordingBuilder(), "Engine handoff failed", { lowered = true }) { fail("handed") }
            fail("handed off")
        } catch (e: RaiseException) {
            assertFalse(lowered)
            assertEquals(ErrorCode.TUNNEL_ERROR, ErrorCode.of(e))
        }
    }

    @Test
    fun `a descriptor the engine refused is a raise failure with its prefix`() {
        var lowered = false

        try {
            engine.handOff(RecordingBuilder(established = { descriptor }), "Engine handoff failed", { lowered = true }) {
                throw IllegalStateException("bad descriptor")
            }
            fail("handed off")
        } catch (e: RaiseException) {
            assertTrue(lowered)
            assertTrue(descriptor.closed)
            assertEquals("Engine handoff failed: bad descriptor", e.message)
        }
    }

    @Test
    fun `the engine takes the descriptor`() {
        var taken: Int? = null
        val reached = mutableListOf<SessionStep>()
        engine.inputs.reached = { reached += it }

        engine.handOff(RecordingBuilder(established = { descriptor }), "Engine handoff failed", {}) { taken = it }

        assertEquals(42, taken)
        assertEquals(listOf(SessionStep.INTERFACE), reached)
        assertTrue(descriptor.closed)
    }

    @Test
    fun `an engine without a proxy mode refuses one`() = runBlocking {
        val bare = object : TunnelEngineStub() {}
        try {
            bare.startProxy(JSONObject("{}")) { true }
            fail("started")
        } catch (e: RaiseException) {
            assertEquals(ErrorCode.TUNNEL_ERROR, ErrorCode.of(e))
        }
        try {
            bare.restartProxy { true }
            fail("restarted")
        } catch (e: SessionException) {
            assertEquals(ErrorCode.TUNNEL_ERROR, ErrorCode.of(e))
        }
        assertEquals("", bare.proxyAddress)
        assertEquals(-1, bare.proxyClients)
    }

    @Test
    fun `an engine without live changes refuses them and leaves the state`() = runBlocking {
        state.set(TunnelState.CONNECTED)
        val bare = object : TunnelEngineStub() {}
        bare.initialize(context, state) { }

        assertFalse(bare.applyConfig(JSONObject("{}"), { RecordingBuilder() }) { true }.applied)
        assertFalse(bare.rebuildInterface(RecordingBuilder()) { true })
        assertEquals(TunnelState.CONNECTED, state.value)
    }

    @Test
    fun `the other abilities answer for an engine without them`() = runBlocking {
        val bare = object : TunnelEngineStub() {}

        assertFalse(bare.isSystemTunnel)
        assertNull(bare.profileConsent(JSONObject("{}")))
        assertFalse(bare.adoptSystemSession())
        assertTrue(bare.hasHandshake)
        assertNull(bare.reachedWithin(1000))
        assertFalse(bare.takesSecondChannel(JSONObject("""{"dualPath": "always"}""")))
        assertEquals(1, bare.channelsInUse)
        assertNull(bare.explainRoute("name.example", emptyList()))
        assertNull(bare.resolverAnswers("1.1.1.1"))
        assertNull(bare.checkResolver("1.1.1.1", "tls"))
        assertNull(bare.recentNames())
        assertNull(bare.askThroughTunnel("name.example", "1.1.1.1"))
        assertTrue(bare.ownResolvers.isEmpty())
        assertEquals(0, bare.pathNarrowerThanInterface())
    }

    @Test
    fun `an address for a route that is not a literal fails with a message for Dart`() {
        try {
            engine.explainRoute("example.org", listOf("not-an-ip"))
            fail("explained")
        } catch (e: IllegalArgumentException) {
            assertFalse("not-an-ip" in e.message.orEmpty())
        }
        assertTrue(engine.askedRoutes.isEmpty())
    }

    @Test
    fun `addresses for a route reach the engine parsed`() {
        assertEquals("{}", engine.explainRoute("example.org", listOf(" 203.0.113.7", "2001:DB8::7")))

        assertEquals(listOf(listOf(parseAddress("203.0.113.7"), parseAddress("2001:db8::7"))), engine.askedRoutes)
    }

    private fun explained(app: String? = null) =
        JSONObject(checkNotNull(engine.explainRoute("example.org", emptyList(), app)) { "no answer" })

    @Test
    fun `an app asked about is answered beside the route, unjudged where the engine keeps no interface`() {
        assertEquals(
            "unjudged",
            explained("com.example.game").getJSONObject("app")
                .getString("verdict"),
        )

        val spec = InterfaceSpec.Builder(blocking = true, mtu = 0).addAddress(subnet("10.8.0.2/32"))
            .includeRoute(subnet("0.0.0.0/0")).excludeApp("com.example.game").build()
        engine.apps = AppSession(spec, null, AppPauses())

        val answer = explained("com.example.game")
        assertEquals("bypass", answer.getJSONObject("app").getString("verdict"))
        assertFalse(explained().has("app"))
    }

    @Test
    fun `a resolver that is not a literal is not known, and the engine is not asked`() {
        assertNull(engine.resolverAnswers("not-an-ip"))
        assertNull(engine.askThroughTunnel("example.org", "not-an-ip"))
        assertNull(engine.checkResolver("not-an-ip", "tls"))
        assertTrue(engine.askedResolvers.isEmpty())

        assertEquals(true, engine.resolverAnswers("1.1.1.1"))
        assertEquals("""{"answers":[]}""", engine.askThroughTunnel("example.org", "[2606:4700:4700::1111]"))
        assertEquals(listOf(parseAddress("1.1.1.1"), parseAddress("2606:4700:4700::1111")), engine.askedResolvers)
    }

    @Test
    fun `waits reach the engine in the width of the bindings, clamped`() {
        engine.reachedWithin(REACH_TIMEOUT_MS.toLong())
        engine.reachedWithin(Long.MAX_VALUE)
        engine.reachedWithin(-1)

        assertEquals(listOf(5_000, Int.MAX_VALUE, 0), engine.askedReach)
        assertEquals(4_000, RESOLVER_PROBE_TIMEOUT_MS)
        assertEquals(12_000, SERVER_LOOKUP_TIMEOUT_MS)
    }

    @Test
    fun `a socket goes to the channel the engine names, and the service refuses one it no longer holds`() {
        val held = 42L
        val bound = mutableListOf<Pair<Int, Long>>()
        engine.inputs.bindToSecondChannel = { descriptor, channel ->
            (channel == held).also { if (it) bound += descriptor to channel }
        }

        assertFalse(engine.bindAsRouter(7, 41))
        assertTrue(engine.bindAsRouter(8, 42))
        assertEquals(listOf(8 to 42L), bound)
    }

    @Test
    fun `cancelling a measurement stops it and throws on`() = runBlocking {
        val measurement = launch(Dispatchers.IO) { engine.pathNarrowerThanInterface() }
        engine.measuring.await()

        measurement.cancelAndJoin()

        assertEquals(1, engine.stopsAsked)
        assertTrue(measurement.isCancelled)
    }

    @Test
    fun `a measurement left alone answers`() = runBlocking {
        engine.release()

        assertEquals(1300, engine.pathNarrowerThanInterface())
        assertEquals(0, engine.stopsAsked)
    }

    @Test
    fun `re-raises carry the protection of the moment`() = runBlocking {
        val protect: (Int) -> Boolean = { true }
        engine.startTunnel(JSONObject("{}"), RecordingBuilder()) { false }

        engine.restartTunnel(RecordingBuilder(), protect)
        engine.restartProxy(protect)

        assertEquals(listOf(protect, protect), engine.restartProtections)
    }

    @Test
    fun `a live change goes through the base in one call, and a stopped engine refuses it`() = runBlocking {
        engine.liveAnswer = true
        engine.startTunnel(JSONObject("""{"domainRules": []}"""), RecordingBuilder()) { true }
        val next = JSONObject("""{"domainRules": [{"kind": "domain"}]}""")

        assertTrue(engine.applyConfig(next, { RecordingBuilder() }) { true }.applied)
        assertSame(next, engine.running)

        engine.stop()
        assertFalse(engine.applyConfig(JSONObject("{}"), { RecordingBuilder() }) { true }.applied)
        assertEquals(listOf(next), engine.liveConfigs)
    }

    @Test
    fun `a rebuild needs a running session`() = runBlocking {
        assertFalse(engine.rebuildInterface(RecordingBuilder()) { true })

        engine.startTunnel(JSONObject("{}"), RecordingBuilder()) { true }

        assertTrue(engine.rebuildInterface(RecordingBuilder()) { true })
        assertEquals(1, engine.rebuilds.size)
    }

    @Test
    fun `whether the second channel is taken is asked of the config`() {
        assertTrue(engine.takesSecondChannel(JSONObject("""{"dualPath": "handover"}""")))
        assertFalse(engine.takesSecondChannel(JSONObject("{}")))
    }

    @Test
    fun `the engine hears of the network under the tunnel`() {
        val fingerprint = NetworkFingerprint(NetworkTransport.WIFI, "192.168.1.0/24", "192.168.1.1")

        engine.underlayNetworkIs(fingerprint)
        engine.underlayNetworkIs(null)

        assertEquals(listOf(fingerprint, null), engine.underlayNetworks)
    }

    @Test
    fun `an engine slot creates once, and a substitute comes only before the first use`() {
        var created = 0
        val slot = EngineSlot<TunnelEngine> { created++; FakeEngine() }
        val substitute = FakeEngine()

        slot.substitute(substitute)
        assertSame(substitute, slot.get())
        assertSame(substitute, slot.get())
        assertEquals(0, created)

        val used = EngineSlot<TunnelEngine> { created++; FakeEngine() }
        val first = used.get()
        assertSame(first, used.get())
        assertEquals(1, created)
        try {
            used.substitute(substitute)
            fail("substituted")
        } catch (e: IllegalStateException) {
            assertSame(first, used.get())
        }
    }

    @Test
    fun `a snapshot where nothing happened is empty whole`() {
        engine.bytes = 0

        assertSame(TunnelStatistics.EMPTY, engine.statistics())
    }

    private val following = """
        "data": {"allowed_ips": ["0.0.0.0/0"], "client_ip": "10.8.1.2", "hostName": "203.0.113.10"},
        "bypassLocalNetwork": true,
        "localNetworks": ["10.0.0.0/8", "10.50.0.0/16", "169.254.0.0/16", "192.168.0.0/16"],
        "connectedLocalNetworks": ["10.0.0.0/8", "192.168.0.0/16"],
        "localNetworkRoutes": [{"network": "10.50.0.0/16", "gateway": "192.168.10.1"}]
    """

    private val followingByRoutes = """{$following, "splitTunnelType": 2, "splitTunnelSites": ["169.254.0.0/16"]}"""

    private val followingByRules = """{$following, "splitTunnelType": 0, "splitTunnelSites": [],
        "domainRules": [
            {"direction": "bypass", "kind": "ip", "value": "169.254.0.0/16"},
            {"direction": "bypass", "kind": "connected", "value": "10.0.0.0/8"},
            {"direction": "bypass", "kind": "connected", "value": "192.168.0.0/16"},
            {"direction": "bypass", "kind": "connected", "value": "10.50.0.0/16"}
        ]}"""

    /** As the WireGuard engine reads its config: its own routes forbid the site lists when they split. */
    private fun wireGuardSpec(text: String): InterfaceSpec {
        val config = JSONObject(text)
        val data = config.getJSONObject("data")
        val allowed = subnetEntries("allowed_ips", data.getJSONArray("allowed_ips").strings("allowed_ips"))
        val sitesForbidden = allowed.any { it != subnet("0.0.0.0/0") && it != subnet("::/0") }
        return InterfaceSpec.Builder(blocking = true, mtu = 0).apply {
            commaSeparatedSubnets("client_ip", data.getString("client_ip")).forEach(::addAddress)
            allowed.forEach(::includeRoute)
        }
            .resolversFrom(config)
            .sitesFrom(config, sitesForbidden)
            .followedNetworksFrom(config, sitesForbidden)
            .appsFrom(config, OWN_PACKAGE)
            .build()
    }

    private fun exclusionsOn(spec: InterfaceSpec, vararg underlay: String): Set<Subnet> {
        engine.setUnderlayAddresses(underlay.map(::subnet))
        return configured(spec).exclusions.toSet()
    }

    @Test
    fun `followed networks leave the tunnel as far as the network holds them`() {
        assertEquals(
            setOf(subnet("169.254.0.0/16"), subnet("192.168.1.0/24"), subnet("10.50.0.0/16")),
            exclusionsOn(wireGuardSpec(followingByRoutes), "192.168.1.23/24", "fe80::1/64")
        )
    }

    @Test
    fun `a gateway network leaves the tunnel on any network`() {
        assertEquals(
            setOf(subnet("169.254.0.0/16"), subnet("10.50.0.0/16")),
            exclusionsOn(wireGuardSpec(followingByRoutes))
        )
    }

    @Test
    fun `under the classifier's rules the interface leaves nothing out`() {
        val spec = wireGuardSpec(followingByRules)

        assertTrue(exclusionsOn(spec, "192.168.1.23/24").isEmpty())
        assertEquals(listOf(subnet("10.50.0.0/16")), spec.followed?.gateways)
    }

    @Test
    fun `one parsed config is built again on the next network`() {
        val spec = wireGuardSpec(followingByRoutes)
        exclusionsOn(spec, "192.168.1.23/24")

        assertEquals(
            setOf(subnet("169.254.0.0/16"), subnet("10.20.0.0/16"), subnet("10.50.0.0/16")),
            exclusionsOn(spec, "10.20.0.5/16")
        )
    }

    @Test
    fun `the local networks move only when what is left out does`() {
        exclusionsOn(wireGuardSpec(followingByRoutes), "192.168.1.23/24")

        engine.setUnderlayAddresses(listOf(subnet("192.168.1.99/24")))
        assertFalse(engine.localNetworksMoved())

        engine.setUnderlayAddresses(listOf(subnet("10.20.0.5/16")))
        assertTrue(engine.localNetworksMoved())

        configured(wireGuardSpec(followingByRoutes))
        assertFalse(engine.localNetworksMoved())
    }

    @Test
    fun `under the classifier's rules the local networks never move`() {
        exclusionsOn(wireGuardSpec(followingByRules), "192.168.1.23/24")

        engine.setUnderlayAddresses(listOf(subnet("10.20.0.5/16")))

        assertFalse(engine.localNetworksMoved())
    }

    @Test
    fun `an engine without its own routes hands the followed networks over as lines`() {
        val spec = routedSpec().followedNetworksFrom(JSONObject("{$following}"), sitesForbidden = false).build()
        engine.setUnderlayAddresses(listOf(subnet("192.168.1.23/24")))

        assertEquals("192.168.1.0/24\n10.50.0.0/16", engine.connectedNetworksText(spec.followed))
    }
}

/** An engine that overrides nothing optional. */
private abstract class TunnelEngineStub : TunnelEngine() {
    override fun onInitialize(context: Context) {}
    override fun sample() = TunnelStatistics.EMPTY
    override suspend fun startTunnel(config: JSONObject, builder: InterfaceBuilder, protect: (Int) -> Boolean) {}
    override fun stop() {}
    override suspend fun restartTunnel(builder: InterfaceBuilder, protect: (Int) -> Boolean) {}
}
