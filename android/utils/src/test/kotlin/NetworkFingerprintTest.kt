package io.verqis.client.util

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class NetworkFingerprintTest {

    private fun wifi(addresses: List<Subnet>, vararg gateways: String) = fingerprintOf(
        NetworkTransport.WIFI,
        addresses,
        gateways.map(::parseAddress)
    )

    @Test
    fun `the subnet is the address with its host bits dropped`() {
        val fingerprint = wifi(listOf(Subnet.of("192.168.1.37", 24)), "192.168.1.1")

        assertEquals(NetworkFingerprint(NetworkTransport.WIFI, "192.168.1.0/24", "192.168.1.1"), fingerprint)
    }

    @Test
    fun `a new address in the same network is the same network`() {
        val first = wifi(listOf(Subnet.of("192.168.1.37", 24)), "192.168.1.1")
        val second = wifi(listOf(Subnet.of("192.168.1.204", 24)), "192.168.1.1")

        assertEquals(first, second)
    }

    @Test
    fun `a prefix that does not end on a byte is masked to the bit`() {
        val fingerprint = wifi(listOf(Subnet.of("10.13.37.5", 20)), "10.13.32.1")

        assertEquals("10.13.32.0/20", fingerprint?.subnet)
    }

    @Test
    fun `the first address of the second family answers when there is no first`() {
        val fingerprint = wifi(
            listOf(Subnet.of("fe80::1", 64), Subnet.of("2001:db8:1:2::5", 64)),
            "2001:db8:1:2::1"
        )

        assertEquals(
            NetworkFingerprint(NetworkTransport.WIFI, "2001:db8:1:2::/64", "2001:db8:1:2::1"),
            fingerprint
        )
    }

    @Test
    fun `a gateway of another family belongs to another network and is dropped`() {
        val fingerprint = wifi(listOf(Subnet.of("192.168.1.37", 24)), "fe80::1")

        assertEquals(NetworkFingerprint(NetworkTransport.WIFI, "192.168.1.0/24", null), fingerprint)
    }

    @Test
    fun `the gateway of the subnet's family answers whichever route came first`() {
        val ipv6First = wifi(listOf(Subnet.of("192.168.1.37", 24)), "fe80::1", "192.168.1.1")
        val ipv4First = wifi(listOf(Subnet.of("192.168.1.37", 24)), "192.168.1.1", "fe80::1")

        assertEquals(NetworkFingerprint(NetworkTransport.WIFI, "192.168.1.0/24", "192.168.1.1"), ipv6First)
        assertEquals(ipv6First, ipv4First)
    }

    @Test
    fun `an on-link default route names no router`() {
        val fingerprint = wifi(listOf(Subnet.of("192.168.1.37", 24)), "0.0.0.0")

        assertNull(fingerprint?.gateway)
    }

    @Test
    fun `a network with nothing but loopback is not a network`() {
        assertNull(wifi(listOf(Subnet.of("127.0.0.1", 8))))
        assertNull(wifi(emptyList(), "192.168.1.1"))
    }

    /** Two homes behind the same router model are one entry, the screen says what matched. */
    @Test
    fun `the commonest home network collides with itself and that is admitted`() {
        val home = wifi(listOf(Subnet.of("192.168.1.10", 24)), "192.168.1.1")
        val elsewhere = wifi(listOf(Subnet.of("192.168.1.99", 24)), "192.168.1.1")

        assertEquals(home, elsewhere)
    }

    @Test
    fun `the transport is part of what is recognised`() {
        val overWifi = wifi(listOf(Subnet.of("192.168.1.37", 24)), "192.168.1.1")
        val overWire = fingerprintOf(
            NetworkTransport.ETHERNET,
            listOf(Subnet.of("192.168.1.37", 24)),
            listOf(parseAddress("192.168.1.1"))
        )

        assertEquals("192.168.1.0/24", overWire?.subnet)
        assertEquals(NetworkTransport.ETHERNET, overWire?.transport)
        assert(overWifi != overWire)
    }
}
