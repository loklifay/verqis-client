package io.verqis.client.xray

import io.verqis.client.protocol.ErrorCode
import io.verqis.client.util.Subnet
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class XraySessionConfigTest {

    private fun spec(extra: String) = interfaceSpecOf(xrayConfig(extra = extra), "io.verqis.client")

    private fun assertBadConfig(field: String? = null, read: () -> Unit) {
        try {
            read()
            fail("read")
        } catch (e: Exception) {
            assertEquals(ErrorCode.INVALID_CONFIG, ErrorCode.of(e))
            field?.let { assertTrue("${e.message} names $it", it in e.message.orEmpty()) }
        }
    }

    @Test
    fun `every IPv6 mode leads the whole IPv4 internet in and nothing out`() {
        for (mode in listOf("", "tunnel", "bypass")) {
            val routes = spec(""", "ipv6Mode": "$mode"""").routes

            assertTrue(routes.all { it.include })
            assertTrue(routes.any { it.subnet == Subnet.parse("0.0.0.0/0") })
        }
    }

    @Test
    fun `IPv6 goes into the tunnel, past it, or nowhere`() {
        assertTrue(spec(""", "ipv6Mode": "tunnel"""").routes.any { it.subnet == Subnet.parse("2000::/3") })
        assertTrue(spec(""", "ipv6Mode": "bypass"""").allowBothFamilies)
        val blocked = spec("")
        assertFalse(blocked.allowBothFamilies)
        assertTrue(blocked.routes.none { it.subnet.family == io.verqis.client.util.AddressFamily.IPV6 })
    }

    @Test
    fun `the interface has its fixed address, does not block, and is 1500 unless the config says`() {
        val spec = spec("")

        assertEquals(listOf(Subnet.parse("10.0.42.2/30")), spec.addresses)
        assertFalse(spec.blocking)
        assertEquals(1500, spec.mtu)
        assertEquals(1400, spec(""", "mtu": " 1400 """").mtu)
        assertEquals(1500, spec(""", "mtu": """"").mtu)
    }

    @Test
    fun `a size that does not read is a bad config naming the field`() {
        assertBadConfig("mtu") { spec(""", "mtu": "fast"""") }
    }

    @Test
    fun `the site lists apply`() {
        val spec = spec(""", "splitTunnelType": 2, "splitTunnelSites": ["198.51.100.0/24"]""")

        assertTrue(spec.routes.any { !it.include && it.subnet == Subnet.parse("198.51.100.0/24") })
    }

    @Test
    fun `the document comes from xray, else ssxray, and must be JSON with a SOCKS inbound`() {
        val shadowsocks = JSONObject().put("ssxray_config_data", JSONObject().put("config", document().toString()))
        assertEquals("tun", coreDocumentOf(shadowsocks, InterfaceInbound).getJSONArray("inbounds").getJSONObject(0).getString("protocol"))

        assertBadConfig { coreDocumentOf(JSONObject("{}"), InterfaceInbound) }
        assertBadConfig { coreDocumentOf(JSONObject().put("xray_config_data", JSONObject().put("config", "")), InterfaceInbound) }
        assertBadConfig { coreDocumentOf(JSONObject().put("xray_config_data", JSONObject().put("config", "not json")), InterfaceInbound) }
        assertBadConfig {
            coreDocumentOf(JSONObject().put("xray_config_data", JSONObject().put("config", """{"outbounds": []}""")), InterfaceInbound)
        }
    }

    @Test
    fun `the key exchange the core reports maps onto the client's codes`() {
        assertEquals(4, postQuantumCode(1))
        assertEquals(5, postQuantumCode(2))
        assertEquals(0, postQuantumCode(0))
        assertEquals(0, postQuantumCode(7))
    }
}
