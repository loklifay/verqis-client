package io.verqis.client.util

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The cases of netkit's `localnet_test.go`: the router and the interface narrow alike. */
class ConnectedNetworksTest {

    private fun networks(vararg texts: String) = texts.map(Subnet::parse)

    private val candidates = networks("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "fc00::/7")

    @Test
    fun `a candidate is narrowed to the subnets it meets`() {
        for ((connected, want) in listOf(
            networks("192.168.1.0/24") to networks("192.168.1.0/24"),
            networks("192.168.0.0/15") to networks("192.168.0.0/16"),
            networks("10.0.0.0/8") to networks("10.0.0.0/8"),
            networks("10.20.0.0/16", "10.0.5.0/24") to networks("10.20.0.0/16", "10.0.5.0/24"),
            networks("fd12:3456::/64") to networks("fd12:3456::/64"),
            networks("203.0.113.0/24", "2001:db8::/64") to networks(),
            networks() to networks(),
        )) {
            assertEquals("narrowed to $connected", want.toSet(), narrowedTo(candidates, connected))
        }
    }

    @Test
    fun `a candidate inside a subnet stays itself`() {
        assertEquals(
            networks("10.20.5.0/24").toSet(),
            narrowedTo(networks("10.20.5.0/24"), networks("10.20.0.0/16"))
        )
    }

    @Test
    fun `a subnet of the other family narrows nothing`() {
        assertTrue(narrowedTo(networks("::/0"), networks("10.0.0.0/8")).isEmpty())
    }

    @Test
    fun `host bits and mapped addresses narrow as their networks, in the order of the candidates`() {
        val got = narrowedTo(
            networks("192.168.5.5/16", "fd12::9/16", "10.1.2.3/8"),
            networks("10.20.5.7/16", "fd12:3456::7/64", "192.168.1.9/24", "::ffff:10.20.5.7/120", "10.20.5.7/16")
        )

        assertEquals(networks("192.168.1.0/24", "fd12:3456::/64", "10.20.0.0/16", "10.20.5.0/24"), got.toList())
    }

    @Test
    fun `two addresses on one subnet give it once`() {
        assertEquals(
            networks("192.168.1.0/24").toSet(),
            narrowedTo(networks("192.168.0.0/16"), networks("192.168.1.0/24", "192.168.1.0/24"))
        )
    }

    @Test
    fun `the subnets are the addresses masked to their on-link length`() {
        val got = connectedSubnets(
            networks("192.168.1.23/24", "2001:db8:1:2::abcd/64", "2001:db8:1:2::1234/64", "10.8.0.5/32")
        )

        assertEquals(networks("192.168.1.0/24", "2001:db8:1:2::/64", "10.8.0.5/32").toSet(), got)
    }

    @Test
    fun `an address every adapter has is no network`() {
        val got = connectedSubnets(
            networks("127.0.0.1/8", "::1/128", "169.254.10.20/16", "fe80::1/64", "0.0.0.0/0", "192.168.1.5/0")
        )

        assertTrue("$got", got.isEmpty())
    }
}
