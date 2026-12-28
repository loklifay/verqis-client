package io.verqis.client.util

import android.content.Context
import android.content.ContextWrapper
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Build
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.shadows.ShadowNetwork

@RunWith(RobolectricTestRunner::class)
class NetworkFactsTest {

    private val v6 = parseAddress("2001:db8::7")
    private val v4 = parseAddress("203.0.113.7")
    private val network: Network = ShadowNetwork.newInstance(7)

    private class FakeConnectivity(
        override val activeNetwork: Network? = null,
        val capabilities: NetworkCapabilities? = null,
        val properties: LinkProperties? = null
    ) : Connectivity {
        override fun capabilities(network: Network) = capabilities
        override fun linkProperties(network: Network) = properties
    }

    private fun active(capabilities: NetworkCapabilities?, properties: LinkProperties? = null) =
        FakeConnectivity(network, capabilities, properties)

    @Test
    fun `ipv4 first when the network carries it`() {
        assertEquals(v4, chooseServerAddress(listOf(v6, v4), true))
    }

    @Test
    fun `ipv6 first when the network does not carry ipv4`() {
        assertEquals(v6, chooseServerAddress(listOf(v4, v6), false))
    }

    @Test
    fun `the only family available is taken`() {
        assertEquals(v6, chooseServerAddress(listOf(v6), true))
        assertEquals(v4, chooseServerAddress(listOf(v4), false))
    }

    @Test
    fun `unknown keeps the system's order`() {
        assertEquals(v6, chooseServerAddress(listOf(v6, v4), null))
    }

    @Test
    fun `an empty list is an argument error`() {
        assertThrows(IllegalArgumentException::class.java) { chooseServerAddress(emptyList(), null) }
    }

    @Test
    fun `validated outranks a portal`() {
        assertEquals(Reachability.VALIDATED, capabilities(validated = true, captivePortal = true).reachability())
        assertEquals(Reachability.PORTAL, capabilities(validated = false, captivePortal = true).reachability())
        assertEquals(Reachability.UNVALIDATED, capabilities(validated = false).reachability())
    }

    @Test
    fun `the active network classification`() {
        assertEquals(Reachability.UNKNOWN, activeReachability(null))
        assertEquals(Reachability.UNVALIDATED, activeReachability(FakeConnectivity()))
        assertEquals(Reachability.UNKNOWN, activeReachability(active(null)))
        assertEquals(Reachability.VALIDATED, activeReachability(active(capabilities())))
        assertEquals(Reachability.UNKNOWN, activeReachability(active(capabilities(vpn = true))))
    }

    @Test
    fun `the wire names dart reads`() {
        assertEquals(
            listOf("unknown", "validated", "unvalidated", "portal"),
            Reachability.entries.map { it.wireName }
        )
    }

    @Test
    fun `the system interface answers when the link leaves mtu at zero`() {
        val wifi = linkProperties(mtu = 0, interfaceName = "wlan0")

        assertEquals(1500, linkMtuOf(wifi, Build.VERSION_CODES.Q) { if (it == "wlan0") 1500 else 0 })
    }

    @Test
    fun `a filled mtu is taken from the link`() {
        val mobile = linkProperties(mtu = 1300, interfaceName = "rmnet0")

        assertEquals(1300, linkMtuOf(mobile, Build.VERSION_CODES.Q) { 9000 })
    }

    @Test
    fun `below android 10 the interface answers even with a filled mtu`() {
        val link = linkProperties(mtu = 1300, interfaceName = "rmnet0")

        assertEquals(9000, linkMtuOf(link, Build.VERSION_CODES.P) { 9000 })
    }

    @Test
    fun `no interface name means zero`() {
        assertEquals(0, linkMtuOf(linkProperties(mtu = 0), Build.VERSION_CODES.Q) { 1500 })
    }

    @Test
    fun `nat64 carries ipv4 from android 11`() {
        val link = linkProperties(addresses = listOf("2001:db8::a/64")).withNat64Prefix("64:ff9b::/96")

        assertTrue(carriesIpv4(link, Build.VERSION_CODES.R))
        assertFalse(carriesIpv4(link, Build.VERSION_CODES.Q))
    }

    @Test
    fun `an ipv4 address carries ipv4`() {
        assertTrue(carriesIpv4(linkProperties(), Build.VERSION_CODES.R))
    }

    @Test
    fun `an active wifi has no tunnel name and answers with its mtu`() {
        val wifi = active(capabilities(wifi = true), linkProperties(mtu = 1500, interfaceName = "wlan0"))

        assertNull(tunnelInterfaceName(wifi))
        assertEquals(1500, activeMtuUnlessVpn(wifi) { it.mtu })
    }

    @Test
    fun `an active vpn has a tunnel name and answers zero`() {
        val tunnel = active(capabilities(vpn = true), linkProperties(interfaceName = "tun1"))

        assertEquals("tun1", tunnelInterfaceName(tunnel))
        assertEquals(0, activeMtuUnlessVpn(tunnel) { 1420 })
    }

    @Test
    fun `missing pieces answer nothing`() {
        assertNull(tunnelInterfaceName(null))
        assertNull(tunnelInterfaceName(FakeConnectivity()))
        assertEquals(0, activeMtuUnlessVpn(null) { 1500 })
        assertEquals(0, activeMtuUnlessVpn(FakeConnectivity()) { 1500 })
        assertEquals(0, activeMtuUnlessVpn(active(null)) { 1500 })
    }

    @Test
    fun `a context without the manager is a named state error`() {
        val bare = object : ContextWrapper(RuntimeEnvironment.getApplication()) {
            override fun getSystemService(name: String): Any? = null
        }
        val context: Context = bare

        val failure = assertThrows(IllegalStateException::class.java) { context.connectivityManager }

        assertTrue(failure.message.orEmpty().contains("ConnectivityManager"))
    }
}
