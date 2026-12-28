package io.verqis.client.service

import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInfo
import android.net.ConnectivityManager
import android.net.ConnectivityManager.NetworkCallback
import android.net.NetworkRequest
import android.net.Uri
import android.os.Handler
import io.verqis.client.protocol.TunnelState
import io.verqis.client.util.parseAddress
import java.net.ServerSocket
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.shadows.ShadowConnectivityManager

/** A system that turns the first [refusals] watches of the underlay down, as one over its per-app limit does. */
@Implements(ConnectivityManager::class)
internal class RefusingUnderlay : ShadowConnectivityManager() {

    @Implementation
    override fun registerBestMatchingNetworkCallback(request: NetworkRequest, callback: NetworkCallback, handler: Handler?) {
        if (refusals > 0) {
            refusals--
            throw RuntimeException("Too many requests")
        }
        super.registerBestMatchingNetworkCallback(request, callback, handler)
    }

    companion object {
        var refusals = 0
    }
}

@RunWith(RobolectricTestRunner::class)
internal class TunnelServiceUnderlayTest : ServiceTest() {

    private fun freePort(): Int = ServerSocket(0).use { it.localPort }

    private fun Harness<*>.watchesUnderlay(): Boolean =
        service.underlay.networkCallback in shadowOf(app.getSystemService(ConnectivityManager::class.java)).networkCallbacks

    private fun proxyConfig(port: Int = freePort()) =
        """{"protocol":"awg","description":"Test","proxy":{"mode":"loopback","port":$port}}"""

    @Test
    fun `the engine starts on the resolvers of the network under it`() {
        val tunnel = awgService()

        tunnel.connectAndWait(link = linkProperties(mtu = 1500, resolvers = listOf("192.0.2.53")))

        assertEquals(listOf(parseAddress("192.0.2.53")), awg.resolversAtStart)
    }

    @Test
    fun `a port is not rebuilt for a narrow path`() {
        val tunnel = awgService()
        awg.pathNarrower = 1280

        tunnel.connectAndWait(proxyConfig())
        settle()

        assertEquals(TunnelState.CONNECTED, tunnel.state)
        assertEquals(0, awg.stops.get())
        assertEquals(0, awg.proxyRestarts.get())
    }

    @Test
    fun `a port that moved to a narrower link opens the port again rather than an interface`() {
        val tunnel = awgService()
        tunnel.connectAndWait(proxyConfig(), link = linkProperties(mtu = 1500))

        tunnel.network(NETWORK_TWO, link = linkProperties(address = "10.0.0.5/24", mtu = 1400))

        waitUntil("the port raised again") { awg.proxyRestarts.get() == 1 && tunnel.state == TunnelState.CONNECTED }
        assertEquals(0, awg.tunnelRestarts.get())
        assertEquals(0, awg.stops.get())
    }

    @Test
    fun `local networks that moved rebuild the interface of a live session`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        awg.localMoved = true

        tunnel.network(NETWORK_TWO, link = linkProperties(address = "10.0.0.5/24"))

        waitUntil("the interface rebuilt") { awg.rebuilds.get() == 1 }
        settle()
        assertEquals(TunnelState.CONNECTED, tunnel.state)
        assertEquals(1, awg.starts.get())
        assertEquals(0, awg.stops.get())
    }

    @Test
    fun `a new mask on the same network rebuilds the interface without a reconnect`() {
        val tunnel = awgService()
        tunnel.connectAndWait(link = linkProperties(address = "192.168.8.10/24"))
        awg.localMoved = true

        tunnel.network(NETWORK_ONE, link = linkProperties(address = "192.168.8.10/25"))
        advance(1_000)

        waitUntil("the interface rebuilt") { awg.rebuilds.get() == 1 }
        settle()
        assertEquals(TunnelState.CONNECTED, tunnel.state)
        assertEquals(1, awg.starts.get())
        assertEquals(0, awg.tunnelRestarts.get())
    }

    @Test
    fun `a new mask told while the handshake is awaited rebuilds the interface once it is up`() {
        val tunnel = awgService()
        awg.announces = false
        tunnel.connect()
        tunnel.network(NETWORK_ONE, link = linkProperties(address = "192.168.8.10/24"))
        waitUntil("the engine started") { awg.starts.get() == 1 }
        awg.localMoved = true

        tunnel.network(NETWORK_ONE, link = linkProperties(address = "192.168.8.10/25"))
        advance(1_000)
        settle()
        assertEquals("not before the session is up", 0, awg.rebuilds.get())
        awg.handshakeArrives()

        waitUntil("the interface rebuilt") { awg.rebuilds.get() == 1 && tunnel.lastStatus() == TunnelState.CONNECTED }
        settle()
        assertEquals(1, awg.rebuilds.get())
        assertEquals(0, awg.tunnelRestarts.get())
    }

    private fun FakeEngine.builtWithout(packageName: String) {
        restoreInterface(rememberedInterface().copy(missingApps = setOf(packageName)))
    }

    private fun install(packageName: String) {
        val info = PackageInfo().apply {
            this.packageName = packageName
            applicationInfo = ApplicationInfo().apply { this.packageName = packageName }
        }
        shadowOf(app.packageManager).installPackage(info)
        app.sendBroadcast(Intent(Intent.ACTION_PACKAGE_ADDED, Uri.fromParts("package", packageName, null)))
    }

    @Test
    fun `an app of the lists installed during a session rebuilds the interface`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        awg.builtWithout("org.example.bank")

        install("org.example.bank")

        waitUntil("the interface rebuilt") { awg.rebuilds.get() == 1 }
        settle()
        assertEquals(TunnelState.CONNECTED, tunnel.state)
        assertEquals(0, awg.tunnelRestarts.get())
        assertEquals(1, awg.starts.get())
    }

    @Test
    fun `an app outside the lists rebuilds nothing`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        awg.builtWithout("org.example.bank")

        install("org.example.game")
        settle()

        assertEquals(0, awg.rebuilds.get())
    }

    @Test
    fun `an app of the lists installed while the handshake is awaited is taken once the session is up`() {
        val tunnel = awgService()
        awg.announces = false
        tunnel.connect()
        waitUntil("the engine started") { awg.starts.get() == 1 }
        awg.builtWithout("org.example.bank")

        install("org.example.bank")
        settle()
        assertEquals("not before the session is up", 0, awg.rebuilds.get())
        awg.handshakeArrives()

        waitUntil("the interface rebuilt") { awg.rebuilds.get() == 1 && tunnel.lastStatus() == TunnelState.CONNECTED }
    }

    @Test
    fun `an engine that rebuilds no interface is raised again for an app of the lists`() {
        val tunnel = xrayService()
        xray.rebuildsInPlace = false
        xray.restartFails = false
        tunnel.connectAndWait("""{"protocol":"xray","description":"X"}""")
        xray.builtWithout("org.example.bank")

        install("org.example.bank")

        waitUntil("raised again") { xray.tunnelRestarts.get() == 1 && tunnel.lastStatus() == TunnelState.CONNECTED }
        settle()
        assertEquals(1, xray.tunnelRestarts.get())
        assertEquals(1, xray.starts.get())
    }

    @Test
    fun `a refused rebuild is tried again without another network event`() {
        val tunnel = awgService()
        tunnel.connectAndWait(link = linkProperties(address = "192.168.8.10/24"))
        awg.localMoved = true
        awg.rebuildRefusals.set(1)

        tunnel.network(NETWORK_ONE, link = linkProperties(address = "192.168.8.10/25"))

        waitUntil("the interface rebuilt again") {
            advance(2_000)
            awg.rebuilds.get() == 2
        }
        settle()
        assertEquals(TunnelState.CONNECTED, tunnel.state)
        assertEquals(0, awg.tunnelRestarts.get())
    }

    @Test
    fun `refused rebuilds are tried a few times and then left`() {
        val tunnel = awgService()
        tunnel.connectAndWait(link = linkProperties(address = "192.168.8.10/24"))
        awg.localMoved = true
        awg.rebuildRefusals.set(Int.MAX_VALUE)

        tunnel.network(NETWORK_ONE, link = linkProperties(address = "192.168.8.10/25"))

        waitUntil("every retry spent") {
            advance(30_000)
            awg.rebuilds.get() == 5
        }
        repeat(4) { advance(30_000) }
        settle()
        assertEquals(5, awg.rebuilds.get())
        assertEquals(TunnelState.CONNECTED, tunnel.state)
    }

    @Test
    fun `local networks left behind by refused rebuilds are told until a rebuild lands`() {
        val tunnel = awgService()
        tunnel.connectAndWait(link = linkProperties(address = "192.168.8.10/24"))
        awg.localMoved = true
        awg.rebuildRefusals.set(5)
        tunnel.network(NETWORK_ONE, link = linkProperties(address = "192.168.8.10/25"))
        waitUntil("every retry spent") {
            advance(30_000)
            awg.rebuilds.get() == 5
        }
        waitUntil("the networks told behind") { tunnel.statuses().last().getBoolean(ChannelKeys.LOCAL_NETWORKS_BEHIND) }

        tunnel.network(NETWORK_TWO, link = linkProperties(address = "10.0.0.5/24"))

        waitUntil("the networks caught up") {
            awg.rebuilds.get() == 6 && !tunnel.statuses().last().getBoolean(ChannelKeys.LOCAL_NETWORKS_BEHIND)
        }
        assertEquals(TunnelState.CONNECTED, tunnel.state)
    }

    @Test
    fun `a stop ends the retries of a refused rebuild`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        awg.localMoved = true
        awg.rebuildRefusals.set(Int.MAX_VALUE)

        tunnel.network(NETWORK_TWO, link = linkProperties(address = "10.0.0.5/24"))
        waitUntil("the rebuild refused") { awg.rebuilds.get() == 1 }
        tunnel.disconnect()
        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
        repeat(4) { advance(30_000) }
        settle()

        assertEquals(1, awg.rebuilds.get())
    }

    @Test
    fun `new resolvers beside a new mtu are still measured past the tunnel`() {
        val tunnel = awgService()
        tunnel.connectAndWait("""{"protocol":"awg","description":"Test","reconnectOnNetworkChange":false}""")
        awg.calls.clear()

        tunnel.network(NETWORK_ONE, link = linkProperties(mtu = 1400, resolvers = listOf("192.168.1.53")))
        advance(1_000)

        waitUntil("reach measured again") { "refreshBypassReach" in awg.calls }
        assertEquals(TunnelState.CONNECTED, tunnel.state)
    }

    @Test
    fun `a stop during such a rebuild leaves the tunnel down`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        awg.localMoved = true
        awg.rebuildGate.close()

        tunnel.network(NETWORK_TWO, link = linkProperties(address = "10.0.0.5/24"))
        waitUntil("the rebuild started") { awg.rebuildGate.entered.get() == 1 }
        tunnel.disconnect()
        awg.rebuildGate.open()

        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
        settle()
        assertEquals(TunnelState.DISCONNECTED, tunnel.state)
        assertEquals(1, awg.starts.get())
        assertEquals(1, awg.rebuilds.get())
    }

    @Test
    fun `a stop before the rebuild cancels it`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        awg.stopGate.close()

        tunnel.disconnect()
        waitUntil("the engine stopping") { awg.stops.get() == 1 }
        awg.localMoved = true
        tunnel.network(NETWORK_TWO, link = linkProperties(address = "10.0.0.5/24"))
        awg.stopGate.open()

        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
        settle()
        assertEquals(0, awg.rebuilds.get())
    }

    @Test
    fun `a port is not rebuilt for local networks`() {
        val tunnel = awgService()
        tunnel.connectAndWait(proxyConfig())
        awg.localMoved = true

        tunnel.network(NETWORK_TWO, link = linkProperties(address = "10.0.0.5/24"))
        settle()

        assertEquals(0, awg.rebuilds.get())
    }

    @Test
    fun `a busy port fails the start before the engine runs`() {
        val tunnel = awgService()
        ServerSocket(0, 1, parseAddress("127.0.0.1")).use { busy ->
            tunnel.connect(proxyConfig(busy.localPort))
            tunnel.network(NETWORK_ONE)
            waitUntil("disconnected") { tunnel.errors().isNotEmpty() && tunnel.state == TunnelState.DISCONNECTED }
        }
        assertEquals(listOf("port_unavailable"), tunnel.errors())
        assertEquals(0, awg.starts.get())
    }

    @Test
    fun `a start with no network under it goes on after the wait on the config alone`() {
        val tunnel = awgService()

        tunnel.connect()

        waitUntil("connected without a network") { tunnel.state == TunnelState.CONNECTED }
        assertTrue(awg.resolversAtStart.isEmpty())
    }

    @Test
    fun `the first network after a blind start is measured past the tunnel`() {
        val tunnel = awgService()
        tunnel.connect()
        waitUntil("connected without a network") { tunnel.state == TunnelState.CONNECTED }
        awg.calls.clear()

        tunnel.network(NETWORK_ONE, link = linkProperties(mtu = 0))

        waitUntil("reach measured on the network") { "refreshBypassReach" in awg.calls }
        assertEquals(0, awg.tunnelRestarts.get())
    }

    @Test
    fun `a blind start takes the size of the first link it learns`() {
        val tunnel = awgService()
        awg.restartFails = false
        tunnel.connect()
        waitUntil("connected without a network") { tunnel.state == TunnelState.CONNECTED }

        tunnel.network(NETWORK_ONE, link = linkProperties(mtu = 1500))

        waitUntil("raised again for the link") { awg.tunnelRestarts.get() == 1 && tunnel.state == TunnelState.CONNECTED }
        tunnel.network(NETWORK_ONE, link = linkProperties(mtu = 1400))
        advance(1_000)
        waitUntil("raised again for the new size") { awg.tunnelRestarts.get() == 2 }
    }

    @Test
    fun `a start with a link of no size takes the first size it is told`() {
        val tunnel = awgService()
        tunnel.connectAndWait(link = linkProperties(mtu = 0))

        tunnel.network(NETWORK_ONE, link = linkProperties(mtu = 1400))
        advance(1_000)

        waitUntil("raised again for the size") { awg.tunnelRestarts.get() == 1 }
    }

    @Test
    fun `a first size told while the handshake is awaited raises the session again once it is up`() {
        val tunnel = awgService()
        awg.restartFails = false
        awg.announces = false
        tunnel.connect()
        tunnel.network(NETWORK_ONE, link = linkProperties(mtu = 0))
        waitUntil("the engine started") { awg.starts.get() == 1 }

        tunnel.network(NETWORK_ONE, link = linkProperties(mtu = 1400))
        advance(1_000)
        settle()
        assertEquals("not before the session is up", 0, awg.tunnelRestarts.get())
        awg.handshakeArrives()

        waitUntil("raised again for the size") { awg.tunnelRestarts.get() == 1 && tunnel.state == TunnelState.CONNECTED }
        settle()
        assertEquals(1, awg.tunnelRestarts.get())
    }

    @Test
    fun `a narrower network taken while the handshake is awaited raises the session again once it is up`() {
        val tunnel = awgService()
        awg.restartFails = false
        awg.announces = false
        tunnel.connect()
        tunnel.network(NETWORK_ONE, link = linkProperties(mtu = 1500))
        waitUntil("the engine started") { awg.starts.get() == 1 }

        tunnel.network(NETWORK_TWO, link = linkProperties(address = "10.0.0.5/24", mtu = 1300))
        settle()
        assertEquals("not before the session is up", 0, awg.tunnelRestarts.get())
        awg.handshakeArrives()

        waitUntil("raised again for the size") { awg.tunnelRestarts.get() == 1 && tunnel.state == TunnelState.CONNECTED }
        settle()
        assertEquals(1, awg.tunnelRestarts.get())
    }

    @Test
    fun `a network of a known size after one of none raises the session again`() {
        val tunnel = awgService()
        awg.restartFails = false
        tunnel.connectAndWait(link = linkProperties(mtu = 0))

        tunnel.network(NETWORK_TWO, link = linkProperties(address = "10.0.0.5/24", mtu = 1300))

        waitUntil("raised again for the size") { awg.tunnelRestarts.get() == 1 && tunnel.state == TunnelState.CONNECTED }
    }

    @Test
    fun `a refused rebuild counts against the networks it was built for`() {
        val tunnel = awgService()
        // Kept off the recovery ladder: a session silent after the move reconnects and ends the retries with it.
        tunnel.connectAndWait(
            """{"protocol":"awg","description":"Test","reconnectOnNetworkChange":false}""",
            link = linkProperties(address = "192.168.8.10/24")
        )
        awg.localMoved = true
        awg.rebuildRefusals.set(5)
        awg.rebuildGate.close()
        tunnel.network(NETWORK_ONE, link = linkProperties(address = "192.168.8.10/25"))
        waitUntil("the rebuild for the first networks") {
            advance(1_000)
            awg.rebuildGate.entered.get() == 1
        }

        tunnel.network(NETWORK_TWO, link = linkProperties(address = "10.0.0.5/24"))
        awg.rebuildGate.open()

        waitUntil("the last retry of the new networks", timeoutMillis = 30_000) {
            advance(30_000)
            awg.rebuilds.get() == 6
        }
        assertEquals(0, awg.rebuildRefusals.get())
    }

    @Test
    fun `new local networks get retries of their own after the old ones ran out`() {
        val tunnel = awgService()
        tunnel.connectAndWait(link = linkProperties(address = "192.168.8.10/24"))
        awg.localMoved = true
        awg.rebuildRefusals.set(5)
        tunnel.network(NETWORK_ONE, link = linkProperties(address = "192.168.8.10/25"))
        waitUntil("every retry spent") {
            advance(30_000)
            awg.rebuilds.get() == 5
        }
        // The count rises before the refusal is taken: a refusal set in between would go to the fifth rebuild.
        waitUntil("the networks told behind") { tunnel.statuses().last().getBoolean(ChannelKeys.LOCAL_NETWORKS_BEHIND) }

        awg.rebuildRefusals.set(1)
        tunnel.network(NETWORK_TWO, link = linkProperties(address = "10.0.0.5/24"))

        waitUntil("the new networks tried again") {
            advance(2_000)
            awg.rebuilds.get() == 7
        }
    }

    @Test
    @Config(shadows = [RefusingUnderlay::class])
    fun `a refused watch of the underlay is asked again within the session`() {
        RefusingUnderlay.refusals = 1
        val tunnel = awgService()

        tunnel.connectAndWait()
        assertFalse(tunnel.watchesUnderlay())
        advance(1_000)

        assertTrue(tunnel.watchesUnderlay())
        awg.localMoved = true
        tunnel.network(NETWORK_ONE, link = linkProperties(address = "192.168.1.10/25"))
        advance(1_000)
        waitUntil("the interface rebuilt") { awg.rebuilds.get() == 1 }
    }

    @Test
    @Config(shadows = [RefusingUnderlay::class])
    fun `a stop between attempts ends the watch of the underlay`() {
        RefusingUnderlay.refusals = 1
        val tunnel = awgService()
        tunnel.connectAndWait()

        tunnel.disconnect()
        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
        advance(120_000)
        settle()

        assertFalse(tunnel.watchesUnderlay())
    }

    private fun Harness<*>.blocked(value: Boolean) {
        service.underlay.networkCallback.onBlockedStatusChanged(NETWORK_ONE, value)
        idle()
    }

    private fun Harness<*>.resized(mtu: Int) {
        network(NETWORK_ONE, link = linkProperties(mtu = mtu))
        advance(1_000)
        settle()
    }

    @Test
    fun `a size told on a network closed to the app waits for it to open`() {
        val tunnel = awgService()
        awg.restartFails = false
        tunnel.connectAndWait(link = linkProperties(mtu = 1500))
        tunnel.blocked(true)

        tunnel.resized(1300)
        advance(100_000)
        settle()
        assertEquals("not while the network is closed", 0, awg.tunnelRestarts.get())
        tunnel.blocked(false)

        waitUntil("raised again for the size") { awg.tunnelRestarts.get() == 1 && tunnel.lastStatus() == TunnelState.CONNECTED }
        settle()
        assertEquals(1, awg.tunnelRestarts.get())
    }

    @Test
    fun `a size taken back before the network opens raises nothing`() {
        val tunnel = awgService()
        tunnel.connectAndWait(link = linkProperties(mtu = 1500))
        tunnel.blocked(true)
        tunnel.resized(1300)

        tunnel.resized(1500)
        tunnel.blocked(false)
        settle()

        assertEquals(0, awg.tunnelRestarts.get())
        assertEquals(TunnelState.CONNECTED, tunnel.state)
    }

    @Test
    fun `a stop before the network opens forgets the size`() {
        val tunnel = awgService()
        tunnel.connectAndWait(link = linkProperties(mtu = 1500))
        tunnel.blocked(true)
        tunnel.resized(1300)

        tunnel.disconnect()
        waitUntil("disconnected") { tunnel.lastStatus() == TunnelState.DISCONNECTED }
        tunnel.blocked(false)
        settle()

        assertEquals(0, awg.tunnelRestarts.get())
        assertEquals(1, awg.starts.get())
        assertEquals(TunnelState.DISCONNECTED, tunnel.state)
    }

    @Test
    fun `an interface outdated on a network closed to the app is rebuilt once it opens`() {
        val tunnel = awgService()
        tunnel.connectAndWait(link = linkProperties(address = "192.168.8.10/24"))
        tunnel.blocked(true)
        awg.localMoved = true

        tunnel.network(NETWORK_ONE, link = linkProperties(address = "192.168.8.10/25"))
        advance(1_000)
        settle()
        assertEquals("not while the network is closed", 0, awg.rebuilds.get())
        tunnel.blocked(false)

        waitUntil("the interface rebuilt") { awg.rebuilds.get() == 1 }
        assertEquals(0, awg.tunnelRestarts.get())
    }

    private fun Harness<*>.appRefused() {
        connectAndWait()
        awg.builtWithout("org.example.bank")
        awg.rebuildRefusals.set(Int.MAX_VALUE)
        install("org.example.bank")
        waitUntil("the app told left out", timeoutMillis = 30_000) {
            advance(30_000)
            statuses().last().getBoolean(ChannelKeys.APPS_BEHIND)
        }
    }

    @Test
    fun `an app every rebuild was refused for is told left out until a rebuild takes it`() {
        val tunnel = awgService()
        tunnel.appRefused()
        val refused = awg.rebuilds.get()
        assertTrue("$refused rebuilds", refused >= 5)

        awg.rebuildRefusals.set(0)

        waitUntil("the app taken") {
            advance(60_000)
            awg.rebuilds.get() > refused && !tunnel.statuses().last().getBoolean(ChannelKeys.APPS_BEHIND)
        }
        settle()
        assertEquals(refused + 1, awg.rebuilds.get())
        assertEquals(TunnelState.CONNECTED, tunnel.state)
        assertEquals(0, awg.tunnelRestarts.get())
    }

    @Test
    fun `a stop ends the rebuilds asked for an app`() {
        val tunnel = awgService()
        tunnel.appRefused()
        settle()

        tunnel.disconnect()
        waitUntil("disconnected") { tunnel.lastStatus() == TunnelState.DISCONNECTED }
        val refused = awg.rebuilds.get()
        repeat(3) { advance(60_000) }
        settle()

        assertEquals(refused, awg.rebuilds.get())
        assertFalse(tunnel.statuses().last().getBoolean(ChannelKeys.APPS_BEHIND))
    }

    private fun Harness<*>.measuring() {
        awg.restartFails = false
        awg.measureGate.close()
        connectAndWait()
        waitUntil("the path measuring") { awg.measureGate.entered.get() == 1 }
    }

    @Test
    fun `a path measured while the network was closed is measured again once it opens`() {
        val tunnel = awgService()
        tunnel.measuring()
        awg.pathAnswers += listOf(1280, 1400)

        tunnel.blocked(true)
        awg.measureGate.open()
        settle()
        assertEquals("not by what a closed network answered", 0, awg.tunnelRestarts.get())
        tunnel.blocked(false)

        waitUntil("raised for the new measurement") { awg.tunnelRestarts.get() == 1 && tunnel.lastStatus() == TunnelState.CONNECTED }
        assertEquals(1400, awg.inputs.pathMtu)
    }

    @Test
    fun `a path measured over a network closed and opened meanwhile is measured again`() {
        val tunnel = awgService()
        tunnel.measuring()
        awg.pathAnswers += listOf(1280, 1400)

        tunnel.blocked(true)
        tunnel.blocked(false)
        awg.measureGate.open()

        waitUntil("raised for the new measurement") { awg.tunnelRestarts.get() == 1 && tunnel.lastStatus() == TunnelState.CONNECTED }
        assertEquals(1400, awg.inputs.pathMtu)
    }

    @Test
    fun `a move onto a network closed at once is answered when it opens`() {
        val tunnel = awgService()
        awg.restartFails = false
        tunnel.connectAndWait(link = linkProperties(mtu = 1500))
        settle()
        val callback = tunnel.service.underlay.networkCallback

        callback.onCapabilitiesChanged(NETWORK_TWO, capabilities())
        callback.onLinkPropertiesChanged(NETWORK_TWO, linkProperties(address = "10.0.0.5/24", mtu = 1300))
        callback.onBlockedStatusChanged(NETWORK_TWO, true)
        settle()
        assertEquals("not while the network is closed", 0, awg.tunnelRestarts.get())
        callback.onBlockedStatusChanged(NETWORK_TWO, false)

        waitUntil("raised for the new network") { awg.tunnelRestarts.get() == 1 && tunnel.lastStatus() == TunnelState.CONNECTED }
        settle()
        assertEquals(1, awg.tunnelRestarts.get())
    }
}
