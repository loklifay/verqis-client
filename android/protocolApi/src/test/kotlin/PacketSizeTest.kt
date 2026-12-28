package io.verqis.client.protocol

import org.junit.Assert.assertEquals
import org.junit.Test

class PacketSizeTest {

    @Test
    fun `a wide link stops at the server's size`() {
        assertEquals(1420, estimatedMtu(linkMtu = 1500, packetCost = 72, carriesIpv6 = false))
    }

    @Test
    fun `a narrow link loses the cost of a packet`() {
        assertEquals(1228, estimatedMtu(linkMtu = 1300, packetCost = 72, carriesIpv6 = false))
    }

    @Test
    fun `IPv6 keeps its minimum`() {
        assertEquals(1280, estimatedMtu(linkMtu = 1300, packetCost = 80, carriesIpv6 = true))
    }

    @Test
    fun `without IPv6 the floor is the IPv4 minimum`() {
        assertEquals(576, estimatedMtu(linkMtu = 600, packetCost = 80, carriesIpv6 = false))
    }
}
