package io.verqis.client.service

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
internal class SessionReadingTest {

    private fun ipv6Of(allowed: String, clientIp: String = "10.8.1.2/32") = SessionReading.of(
        JSONObject("""{"protocol":"awg","awg_config_data":{"allowed_ips":$allowed,"client_ip":"$clientIp"}}""")
    ).ipv6

    @Test
    fun `the WireGuard family is read off its routes and address`() {
        assertEquals("bypass", ipv6Of("""["0.0.0.0/0"]"""))
        assertEquals("block", ipv6Of("""["0.0.0.0/0", " ::/0 "]"""))
        assertEquals("tunnel", ipv6Of("""["0.0.0.0/0", "::/0"]""", clientIp = "10.8.1.2/32, fd00::2/128"))
        assertEquals("a route narrower than the default is not the family", "bypass", ipv6Of("""["0.0.0.0/0", "::/1"]"""))
    }

    @Test
    fun `a config naming no routes says nothing about the family`() {
        assertEquals("", ipv6Of("[]"))
        assertEquals("", SessionReading.of(JSONObject("""{"protocol":"ikev2"}""")).ipv6)
    }

    @Test
    fun `the word of the config comes before its routes`() {
        val reading = SessionReading.of(
            JSONObject("""{"protocol":"xray","ipv6Mode":"tunnel","xray_config_data":{"allowed_ips":["0.0.0.0/0"]}}""")
        )

        assertEquals("tunnel", reading.ipv6)
        assertEquals("", SessionReading.of(JSONObject("""{"protocol":"xray","ipv6Mode":"all"}""")).ipv6)
    }

    @Test
    fun `the resolver is the primary server and the transport the config names`() {
        val reading = SessionReading.of(
            JSONObject(
                """{"protocol":"awg","sessionContainer":"amnezia-awg","sessionVariant":"a|amnezia-awg|51820",""" +
                    """"dns1":"1.1.1.1","dns2":"8.8.8.8",""" +
                    """"dnsTransport":"tls","systemDns":true,"sessionTerms":{"anchorServerId":"b"}}"""
            )
        )

        assertEquals(
            SessionReading(
                container = "amnezia-awg",
                variant = "a|amnezia-awg|51820",
                protocol = "awg",
                resolverAddress = "1.1.1.1",
                resolverTransport = "tls",
                systemDns = true,
                terms = """{"anchorServerId":"b"}""",
            ),
            reading,
        )
    }

    private fun nameIsAddress(description: String, root: String = "", data: String = "") = SessionReading.of(
        JSONObject("""{"protocol":"awg","description":"$description","hostName":"$root","awg_config_data":{"hostName":"$data"}}""")
    ).nameIsAddress

    @Test
    fun `a name that is the server's host or an address is an address, as the desktop service reads it`() {
        assertTrue(nameIsAddress("VPN.example.com", data = "vpn.example.com", root = "other.example"))
        assertTrue("the root's host where the protocol names none", nameIsAddress("vpn.example.com", root = "vpn.example.com"))
        assertTrue(nameIsAddress("203.0.113.7"))
        assertTrue(nameIsAddress("2001:db8::7"))
        assertFalse(nameIsAddress("Flat", data = "vpn.example.com"))
        assertFalse("the protocol's host comes first", nameIsAddress("other.example", data = "vpn.example.com", root = "other.example"))
        assertFalse(nameIsAddress("", data = ""))
        assertFalse("a bracketed literal is not an address to the desktop service", nameIsAddress("[2001:db8::7]"))
    }
}
