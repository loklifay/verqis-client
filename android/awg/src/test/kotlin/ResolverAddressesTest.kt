package io.verqis.client.awg

import io.verqis.client.protocol.InterfaceSpec
import io.verqis.client.protocol.globalRoutes
import io.verqis.client.protocol.resolversFrom
import io.verqis.client.util.Subnet
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment

@RunWith(RobolectricTestRunner::class)
class ResolverAddressesTest {

    private fun policy(config: String): RouterPolicy =
        policyOf(RuntimeEnvironment.getApplication(), JSONObject(config), tunnelled = true)

    private fun needsResolver(config: String): Boolean = policy(config).needsResolver

    private fun ruled(rule: String): String = """{"splitTunnelDefault":"tunnel","domainRules":[$rule]}"""

    @Test
    fun `a rule about a name is what raises a resolver`() {
        assertTrue(needsResolver(ruled("""{"kind":"zone","value":"ru","direction":"bypass"}""")))
        assertTrue(needsResolver(ruled("""{"kind":"domain","value":"a.ru","direction":"tunnel"}""")))
        assertTrue(needsResolver(ruled("""{"kind":"regex","value":"googlevideo","direction":"bypass"}""")))
        assertTrue(needsResolver(ruled("""{"kind":"list","value":"${"a".repeat(64)}","direction":"tunnel"}""")))
    }

    @Test
    fun `a policy of addresses alone leaves the resolvers of the configuration`() {
        assertFalse(needsResolver(ruled("""{"kind":"ip","value":"10.0.0.0/8","direction":"bypass"}""")))
        assertFalse(needsResolver(ruled("")))
        assertFalse(needsResolver("""{"splitTunnelDefault":"tunnel"}"""))
    }

    @Test
    fun `unreadable rules raise nothing`() {
        assertFalse(needsResolver("{}"))
        assertFalse(needsResolver("""{"domainRules":"not an array"}"""))
        assertFalse(needsResolver("""{"domainRules":["zone",{"value":"ru"}]}"""))
    }

    @Test
    fun `each family the tunnel carries gets an address and no other does`() {
        assertEquals(
            listOf(RESOLVER_V4),
            resolverAddresses(carriesIpv4 = true, carriesIpv6 = false).map { it.hostAddress }
        )
        assertEquals(
            listOf("fd00:198:18:0:0:0:0:53"),
            resolverAddresses(carriesIpv4 = false, carriesIpv6 = true).map { it.hostAddress }
        )
        assertEquals(
            2,
            resolverAddresses(carriesIpv4 = true, carriesIpv6 = true).size
        )
        assertTrue(resolverAddresses(carriesIpv4 = false, carriesIpv6 = false).isEmpty())
    }

    @Test
    fun `an encrypted transport raises a resolver of its own`() {
        assertTrue(needsResolver("""{"splitTunnelDefault":"tunnel","dnsTransport":"tls"}"""))
        assertTrue(needsResolver("""{"splitTunnelDefault":"tunnel","dnsTransport":"https"}"""))
    }

    @Test
    fun `the open transport raises nothing by itself`() {
        assertFalse(needsResolver("""{"splitTunnelDefault":"tunnel","dnsTransport":"plain"}"""))
        assertFalse(needsResolver("""{"splitTunnelDefault":"tunnel","dnsTransport":""}"""))
    }

    @Test
    fun `a name of one's own raises a resolver to answer it`() {
        assertTrue(needsResolver("""{"splitTunnelDefault":"tunnel","dnsRecords":[{"name":"api.stand.example","ipv4":"192.0.2.40"}]}"""))
        assertFalse(needsResolver("""{"splitTunnelDefault":"tunnel","dnsRecords":[]}"""))
    }

    @Test
    fun `a session without a server answers a name of one's own too`() {
        val config = """{"splitTunnelDefault":"bypass","dnsRecords":[{"name":"api.stand.example","ipv4":"192.0.2.40"}]}"""

        val policy = policyOf(RuntimeEnvironment.getApplication(), JSONObject(config), tunnelled = false)

        assertTrue(policy.needsResolver)
        assertTrue(JSONObject(policy.document).has("dnsRecords"))
    }

    @Test
    fun `a name asked elsewhere raises a resolver to ask there`() {
        assertTrue(needsResolver("""{"resolverRules":[{"kind":"zone","value":"corp.example","resolver":"10.0.0.53"}]}"""))
        assertTrue(needsResolver("""{"bypassLocalNetwork":true}"""))
        assertFalse(needsResolver("""{"bypassLocalNetwork":true,"tunnelOnlyDns":true}"""))
        assertFalse(needsResolver("""{"resolveBypassLocally":true,"resolverRules":[]}"""))
    }

    @Test
    fun `without a resolver to forward to none is raised`() {
        fun addressesWith(resolvers: String) = resolverAddressesFor(
            InterfaceSpec.Builder(blocking = true, mtu = 0)
                .addAddress(Subnet.parse("10.8.1.2/32"))
                .globalRoutes()
                .resolversFrom(JSONObject(resolvers))
                .build(),
            policy("""{"dnsTransport":"tls"}""")
        )

        assertTrue(addressesWith("{}").isEmpty())
        assertEquals(listOf(RESOLVER_V4), addressesWith("""{"dns1":"10.8.1.1"}""").map { it.hostAddress })
    }
}
