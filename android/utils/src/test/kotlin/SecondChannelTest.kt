package io.verqis.client.util

import android.net.ConnectivityManager
import android.net.ConnectivityManager.NetworkCallback
import android.net.IpPrefix
import android.net.LinkAddress
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkRequest
import android.net.RouteInfo
import android.os.Handler
import android.os.Looper
import androidx.core.content.getSystemService
import io.verqis.client.util.LinkFamilies
import io.verqis.client.util.NetworkTransport
import java.net.InetAddress
import java.time.Duration
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.yield
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.shadows.ShadowConnectivityManager
import org.robolectric.shadows.ShadowNetwork

class SecondChannelNewsTest {

    private val wifi = LinkView(metered = false, mtu = 1500, blocked = false)

    @Test
    fun `a link is said once both halves of it are known`() {
        assertEquals(LinkNews.NONE, newsOf(said = null, view = null))
        assertEquals(LinkNews.USABLE, newsOf(said = null, view = wifi))
    }

    @Test
    fun `the same view twice is said once`() {
        assertEquals(LinkNews.NONE, newsOf(said = wifi, view = wifi))
    }

    @Test
    fun `a change of cost or size is said again`() {
        assertEquals(LinkNews.USABLE, newsOf(said = wifi, view = wifi.copy(metered = true)))
        assertEquals(LinkNews.USABLE, newsOf(said = wifi, view = wifi.copy(mtu = 1280)))
    }

    @Test
    fun `a block takes a usable link away and lifting it brings the link back`() {
        val blocked = wifi.copy(blocked = true)

        assertEquals(LinkNews.GONE, newsOf(said = wifi, view = blocked))
        assertEquals(LinkNews.USABLE, newsOf(said = blocked, view = wifi))
    }

    @Test
    fun `a link blocked from the start was never usable and is not said gone`() {
        assertEquals(LinkNews.NONE, newsOf(said = null, view = wifi.copy(blocked = true)))
    }

    @Test
    fun `a link smaller than the session's does not carry it`() {
        assertEquals(false, fitsSession(linkMtu = 1300, sessionMtu = 1500))
        assertEquals(true, fitsSession(linkMtu = 1500, sessionMtu = 1500))
        assertEquals(true, fitsSession(linkMtu = 1500, sessionMtu = 1300))
    }

    @Test
    fun `a size nobody knows is taken as fitting`() {
        assertEquals(true, fitsSession(linkMtu = 0, sessionMtu = 1500))
        assertEquals(true, fitsSession(linkMtu = 1300, sessionMtu = 0))
    }

    @Test
    fun `a change of the families a link carries is said again`() {
        assertEquals(
            LinkNews.USABLE,
            newsOf(said = wifi, view = wifi.copy(families = LinkFamilies(ipv4 = false, ipv6 = true)))
        )
    }
}

@RunWith(RobolectricTestRunner::class)
class LinkFamiliesTest {

    private fun link(addresses: List<String>, gateways: List<String> = emptyList()): LinkProperties =
        LinkProperties().apply {
            setLinkAddresses(addresses.map { linkAddress(InetAddress.getByName(it), if (':' in it) 64 else 24) })
            for (gateway in gateways) addRoute(this, defaultRoute(InetAddress.getByName(gateway)))
        }

    /** Hidden from the SDK, not from the runtime Robolectric loads. */
    private fun defaultRoute(gateway: InetAddress): RouteInfo =
        RouteInfo::class.java.getConstructor(InetAddress::class.java).newInstance(gateway)

    private fun addRoute(link: LinkProperties, route: RouteInfo) {
        LinkProperties::class.java.getMethod("addRoute", RouteInfo::class.java).invoke(link, route)
    }

    private fun linkAddress(address: InetAddress, prefixLength: Int): LinkAddress =
        LinkAddress::class.java
            .getConstructor(InetAddress::class.java, Int::class.javaPrimitiveType)
            .newInstance(address, prefixLength)

    @Test
    fun `a dual-stack link carries both families`() {
        val properties = link(listOf("192.168.1.10", "2001:db8::10"), gateways = listOf("192.168.1.1", "fe80::1"))

        assertEquals(LinkFamilies(ipv4 = true, ipv6 = true), familiesOf(properties))
    }

    @Test
    fun `an IPv6-only link without translation carries no IPv4`() {
        val properties = link(listOf("2001:db8::10"), gateways = listOf("fe80::1"))

        assertEquals(LinkFamilies(ipv4 = false, ipv6 = true), familiesOf(properties))
    }

    @Test
    fun `a NAT64 prefix carries IPv4 over an IPv6-only link`() {
        val properties = link(listOf("2001:db8::10"), gateways = listOf("fe80::1")).apply {
            nat64Prefix = IpPrefix(InetAddress.getByName("64:ff9b::"), 96)
        }

        assertEquals(LinkFamilies(ipv4 = true, ipv6 = true), familiesOf(properties))
    }

    @Test
    fun `IPv6 needs a global address and a default route`() {
        assertFalse(familiesOf(link(listOf("192.168.1.10", "fe80::10"), gateways = listOf("fe80::1"))).ipv6)
        assertFalse(familiesOf(link(listOf("192.168.1.10", "fd00::10"), gateways = listOf("fe80::1"))).ipv6)
        assertFalse(familiesOf(link(listOf("192.168.1.10", "2001:db8::10"))).ipv6)
    }
}

@RunWith(RobolectricTestRunner::class)
class SecondChannelLiveLinkTest {

    private val application = RuntimeEnvironment.getApplication()
    private val connectivityManager = checkNotNull(application.getSystemService<ConnectivityManager>())
    private val channel = SecondChannel(application, {}, {}, { _, _ -> })

    private val listening
        get() = shadowOf(connectivityManager).networkCallbacks

    @Test
    fun `a link already up is read from what it says, not from a remembered size`() = runBlocking {
        val size = async { channel.liveLinkMtu(NetworkTransport.CELLULAR, 2_000) }
        yield()

        listening.single().onLinkPropertiesChanged(
            ShadowNetwork.newInstance(7),
            LinkProperties().apply { mtu = 1280 }
        )

        assertEquals(1280, size.await())
        assertTrue(listening.isEmpty())
    }

    @Test
    fun `with no link of the kind up the size is unknown and nothing is left listening`() = runBlocking {
        assertEquals(0, channel.liveLinkMtu(NetworkTransport.CELLULAR, 50))
        assertTrue(listening.isEmpty())
    }
}

/** A system that turns the first [refusals] requests and listens down, as one over its per-app limit does. */
@Implements(ConnectivityManager::class)
class RefusingConnectivityManager : ShadowConnectivityManager() {

    @Implementation
    override fun requestNetwork(request: NetworkRequest, callback: NetworkCallback, handler: Handler) {
        asked++
        if (refusals > 0) {
            refusals--
            throw RuntimeException("Too many requests")
        }
        super.requestNetwork(request, callback, handler)
    }

    /** Counted apart: the shadow's own requests pass through here, without a handler. */
    @Implementation
    override fun registerNetworkCallback(request: NetworkRequest, callback: NetworkCallback, handler: Handler?) {
        listens++
        if (listenRefusals > 0) {
            listenRefusals--
            throw RuntimeException("Too many requests")
        }
        super.registerNetworkCallback(request, callback, handler)
    }

    companion object {
        var refusals = 0
        var asked = 0
        var listenRefusals = 0
        var listens = 0
    }
}

@RunWith(RobolectricTestRunner::class)
@Config(shadows = [RefusingConnectivityManager::class])
class SecondChannelHoldTest {

    private val application = RuntimeEnvironment.getApplication()
    private val connectivityManager = checkNotNull(application.getSystemService<ConnectivityManager>())
    private val heldOn = mutableListOf<NetworkTransport>()
    private val usable = mutableListOf<Long>()
    private val lost = mutableListOf<Long>()
    private val channel = SecondChannel(application, { heldOn += it }, { usable += it }, { link, _ -> lost += link })

    private val listening
        get() = shadowOf(connectivityManager).networkCallbacks

    @Before
    fun refuseNothing() {
        RefusingConnectivityManager.refusals = 0
        RefusingConnectivityManager.asked = 0
    }

    private fun waitFor(duration: Duration) = shadowOf(Looper.getMainLooper()).idleFor(duration)

    private fun NetworkCallback.comes(network: Network, mtu: Int = 1500) {
        onAvailable(network)
        onCapabilitiesChanged(network, capabilities())
        onLinkPropertiesChanged(network, linkProperties(mtu = mtu))
        onBlockedStatusChanged(network, false)
    }

    @Test
    fun `a registered request with no network yet is held`() {
        channel.hold(NetworkTransport.CELLULAR)

        assertEquals(listOf(NetworkTransport.CELLULAR), heldOn)
        assertEquals(NetworkTransport.CELLULAR, channel.heldTransport)
        assertEquals(1, listening.size)
    }

    @Test
    fun `a refused request is not held and is asked again by itself`() {
        RefusingConnectivityManager.refusals = 1

        channel.hold(NetworkTransport.CELLULAR)

        assertEquals(emptyList<NetworkTransport>(), heldOn)
        assertNull(channel.heldTransport)
        assertTrue(listening.isEmpty())

        waitFor(Duration.ofSeconds(1))

        assertEquals(listOf(NetworkTransport.CELLULAR), heldOn)
        assertEquals(NetworkTransport.CELLULAR, channel.heldTransport)
        assertEquals(1, listening.size)
    }

    @Test
    fun `a request refused again waits longer each time and needs nothing else to happen`() {
        RefusingConnectivityManager.refusals = 3

        channel.hold(NetworkTransport.CELLULAR)
        waitFor(Duration.ofSeconds(1))
        assertEquals(2, RefusingConnectivityManager.asked)
        waitFor(Duration.ofSeconds(1))
        assertEquals(2, RefusingConnectivityManager.asked)
        waitFor(Duration.ofSeconds(1))
        assertEquals(3, RefusingConnectivityManager.asked)
        waitFor(Duration.ofMinutes(5))

        assertEquals(4, RefusingConnectivityManager.asked)
        assertEquals(listOf(NetworkTransport.CELLULAR), heldOn)
        assertEquals(1, listening.size)
    }

    @Test
    fun `asking for the same link while the request waits does not ask twice`() {
        RefusingConnectivityManager.refusals = 1

        channel.hold(NetworkTransport.CELLULAR)
        channel.hold(NetworkTransport.CELLULAR)
        waitFor(Duration.ofMinutes(5))

        assertEquals(2, RefusingConnectivityManager.asked)
        assertEquals(listOf(NetworkTransport.CELLULAR), heldOn)
    }

    @Test
    fun `a request let go before it is asked again stays let go`() {
        RefusingConnectivityManager.refusals = 1

        channel.hold(NetworkTransport.CELLULAR)
        channel.release()
        waitFor(Duration.ofMinutes(5))

        assertEquals(1, RefusingConnectivityManager.asked)
        assertEquals(emptyList<NetworkTransport>(), heldOn)
        assertTrue(listening.isEmpty())
    }

    @Test
    fun `a request for another kind of link replaces the one waiting`() {
        RefusingConnectivityManager.refusals = 1

        channel.hold(NetworkTransport.CELLULAR)
        channel.hold(NetworkTransport.WIFI)
        waitFor(Duration.ofMinutes(5))

        assertEquals(2, RefusingConnectivityManager.asked)
        assertEquals(listOf(NetworkTransport.WIFI), heldOn)
        assertEquals(NetworkTransport.WIFI, channel.heldTransport)
        assertEquals(1, listening.size)
    }

    @Test
    fun `a request the system gives up is asked again and then carries a network`() {
        channel.hold(NetworkTransport.CELLULAR)
        val given = listening.single()

        given.onUnavailable()

        assertNull(channel.heldTransport)
        assertFalse(channel.hold(NetworkTransport.CELLULAR))
        waitFor(Duration.ofSeconds(1))
        assertEquals(2, RefusingConnectivityManager.asked)
        assertEquals(listOf(NetworkTransport.CELLULAR, NetworkTransport.CELLULAR), heldOn)

        val cellular = ShadowNetwork.newInstance(21)
        listening.single { it !== given }.comes(cellular)

        assertEquals(listOf(cellular.networkHandle), usable)
        assertTrue(channel.hold(NetworkTransport.CELLULAR))
    }

    @Test
    fun `a request given up and then let go is not asked again`() {
        channel.hold(NetworkTransport.CELLULAR)
        listening.single().onUnavailable()

        channel.release()
        waitFor(Duration.ofMinutes(5))

        assertEquals(1, RefusingConnectivityManager.asked)
    }

    @Test
    fun `a network given up with its request is said lost`() {
        channel.hold(NetworkTransport.CELLULAR)
        val request = listening.single()
        val cellular = ShadowNetwork.newInstance(22)
        request.comes(cellular)

        request.onUnavailable()

        assertEquals(listOf(cellular.networkHandle), lost)
        assertNull(channel.network(cellular.networkHandle))
    }

    /** The request follows one network: the system moves it to a better one without a loss for the last. */
    @Test
    fun `a network that replaces the one carried lets the old one go`() {
        channel.hold(NetworkTransport.CELLULAR)
        val request = listening.single()
        val first = ShadowNetwork.newInstance(23)
        val second = ShadowNetwork.newInstance(24)
        request.comes(first)

        request.comes(second, mtu = 1280)

        assertEquals(listOf(first.networkHandle), lost)
        assertNull(channel.network(first.networkHandle))
        assertEquals(listOf(first.networkHandle, second.networkHandle), usable)
        assertEquals(1280, channel.linkMtu(second.networkHandle))
    }

    @Test
    fun `a link is not said usable before the system says whether the app may use it`() {
        channel.hold(NetworkTransport.CELLULAR)
        val request = listening.single()
        val cellular = ShadowNetwork.newInstance(25)

        request.onAvailable(cellular)
        request.onCapabilitiesChanged(cellular, capabilities())
        request.onLinkPropertiesChanged(cellular, linkProperties())
        assertEquals(emptyList<Long>(), usable)

        request.onBlockedStatusChanged(cellular, true)
        assertEquals(emptyList<Long>(), usable)
        assertEquals(emptyList<Long>(), lost)

        request.onBlockedStatusChanged(cellular, false)
        assertEquals(listOf(cellular.networkHandle), usable)
    }
}
