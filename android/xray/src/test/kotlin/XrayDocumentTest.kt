package io.verqis.client.xray

import io.verqis.client.protocol.BadConfigException
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** Cases shared with the desktop service: both cores are handed the same document. */
@RunWith(RobolectricTestRunner::class)
class XrayDocumentTest {

    @Test
    fun `every document of the shared cases comes out the same way`() {
        val file = JSONObject(cases())
        val inbound = file.getJSONObject("inbound").let {
            LocalInbound(it.getString("listen"), it.getInt("port"), it.getString("user"), it.getString("password"))
        }
        val cases = file.getJSONArray("cases")
        assertTrue("no cases in the file", cases.length() > 0)

        for (index in 0 until cases.length()) {
            val testCase = cases.getJSONObject(index)
            val name = testCase.getString("name")
            val document = testCase.getJSONObject("document")
            val chosen = inbound.takeUnless { testCase.optString("inbound") == "none" }

            if (testCase.optBoolean("refused")) {
                try {
                    XrayDocument.sanitize(document, chosen)
                    fail("$name: accepted")
                } catch (_: BadConfigException) {
                }
                continue
            }

            XrayDocument.sanitize(document, chosen)
            assertEquals(name, plain(testCase.getJSONObject("expected")), plain(document))
        }
    }

    @Test
    fun `a tunnel leaves one tun inbound with the tag and sniffing of the socks one`() {
        val sniffing = JSONObject().put("enabled", true).put("routeOnly", true)
        val document = JSONObject().put(
            "inbounds",
            JSONArray()
                .put(JSONObject().put("protocol", "http").put("listen", "0.0.0.0").put("port", 8080))
                .put(
                    JSONObject()
                        .put("protocol", "socks")
                        .put("tag", "socks-in")
                        .put("listen", "0.0.0.0")
                        .put("port", 10808)
                        .put("settings", JSONObject().put("auth", "noauth"))
                        .put("sniffing", sniffing)
                )
        )

        XrayDocument.sanitize(document, InterfaceInbound)

        val expected = JSONArray().put(
            JSONObject().put("protocol", "tun").put("tag", "socks-in").put("sniffing", sniffing)
        )
        assertEquals(plain(expected), plain(document.getJSONArray("inbounds")))
    }

    // The outbound counts nothing before it has dialled, so a dead server would read as an idle session.
    @Test
    fun `a tunnel counts what applications send through its inbound`() {
        val document = JSONObject().put(
            "inbounds",
            JSONArray().put(JSONObject().put("protocol", "socks").put("port", 10808))
        )

        XrayDocument.sanitize(document, InterfaceInbound)

        assertEquals(XrayDocument.TUN_TAG, document.getJSONArray("inbounds").getJSONObject(0).getString("tag"))
        assertTrue(
            document.getJSONObject("policy").getJSONObject("system").getBoolean("statsInboundUplink")
        )
    }

    @Test
    fun `the host in another case is the same server, resolved once`() {
        val document = JSONObject(
            """
            {"outbounds": [
              {"protocol": "vless", "settings": {"address": "VPN.Example.org"}},
              {"protocol": "trojan", "settings": {"address": "spare.example.org"}}
            ]}
            """
        )

        assertEquals(
            listOf("vpn.example.org", "spare.example.org"),
            XrayDocument.namesToResolve(document, "vpn.example.org")
        )
        val rewritten = XrayDocument.withServerAddresses(document, mapOf("vpn.example.org" to "198.51.100.7"))
        assertEquals(
            "198.51.100.7",
            rewritten.getJSONArray("outbounds").getJSONObject(0).getJSONObject("settings").getString("address")
        )
    }

    @Test
    fun `every server of a balancer is an address to resolve, and nothing local is, as on the desktop`() {
        val cases = JSONObject(resource("xray_server_addresses_cases.json")).getJSONArray("cases")
        assertTrue("no cases in the file", cases.length() > 0)

        for (index in 0 until cases.length()) {
            val testCase = cases.getJSONObject(index)
            val expected = testCase.getJSONArray("expected").let { list ->
                (0 until list.length()).map { list.getString(it) }
            }
            assertEquals(
                testCase.getString("name"),
                expected,
                XrayDocument.serverAddresses(testCase.getJSONObject("document")).toList()
            )
        }
    }

    @Test
    fun `a TCP handshake confirms only a direct outbound over TCP, as on the desktop`() {
        val cases = JSONObject(resource("xray_tcp_cases.json")).getJSONArray("cases")
        assertTrue("no cases in the file", cases.length() > 0)

        for (index in 0 until cases.length()) {
            val testCase = cases.getJSONObject(index)
            val outbound = testCase.getJSONObject("outbound")
            assertEquals(outbound.toString(), testCase.getBoolean("tcp"), XrayDocument.overTcp(outbound))
        }
    }

    @Test
    fun `a server's address goes in and its port is chosen as on the desktop`() {
        val file = JSONObject(resource("xray_server_rewrite_cases.json"))
        val address = file.getString("address")
        val cases = file.getJSONArray("cases")
        assertTrue("no cases in the file", cases.length() > 0)

        for (index in 0 until cases.length()) {
            val testCase = cases.getJSONObject(index)
            val name = testCase.getString("name")
            val document = testCase.getJSONObject("document")
            testCase.optJSONObject("ports")?.let { ports ->
                val chosen = XrayDocument.tcpPorts(document)
                for (host in ports.keys()) {
                    val port = if (ports.isNull(host)) null else ports.getInt(host)
                    assertEquals("$name: $host", port, chosen[host])
                }
            }
            val rewrite = testCase.optJSONObject("rewrite") ?: continue
            val written = document.toString()
            val rewritten = XrayDocument.withServerAddresses(document, mapOf(rewrite.getString("host") to address))
            assertEquals(name, plain(rewrite.getJSONObject("expected")), plain(rewritten))
            assertEquals("$name: the document itself", written, document.toString())
        }
    }

    @Test
    fun `every server's address goes in at once, a name of its own and one not found staying`() {
        val cases = JSONObject(resource("xray_server_rewrite_cases.json")).getJSONArray("together")
        assertTrue("no cases in the file", cases.length() > 0)

        for (index in 0 until cases.length()) {
            val testCase = cases.getJSONObject(index)
            val document = testCase.getJSONObject("document")
            val addresses = testCase.getJSONObject("addresses")
            val rewritten = XrayDocument.withServerAddresses(document, addresses.keys().asSequence().associateWith(addresses::getString))
            assertEquals(testCase.getString("name"), plain(testCase.getJSONObject("expected")), plain(rewritten))
        }
    }

    @Test
    fun `only the outbounds an address goes into are copied, everything else keeping its place`() {
        val document = JSONObject(
            """{"log":{"access":"none"},"outbounds":[
              {"tag":"proxy","protocol":"vless","settings":{"address":"vpn.example.org","users":null},"mux":{}},
              {"tag":"direct","protocol":"freedom"}
            ],"routing":{"rules":[{"outboundTag":"direct"}]}}"""
        )

        val rewritten = XrayDocument.withServerAddresses(document, mapOf("vpn.example.org" to "198.51.100.7"))

        assertEquals(document.toString().replace("vpn.example.org", "198.51.100.7"), rewritten.toString())
        assertSame(document.getJSONObject("routing"), rewritten.getJSONObject("routing"))
        assertSame(document.getJSONArray("outbounds").get(1), rewritten.getJSONArray("outbounds").get(1))
        assertSame(document, XrayDocument.withServerAddresses(document, mapOf("spare.example.org" to "198.51.100.7")))
    }

    private fun cases(): String = resource("xray_document_cases.json")

    private fun resource(name: String): String =
        checkNotNull(javaClass.classLoader?.getResource(name)) {
            "the cases are not on the test classpath"
        }.readText()

    /** Numbers as doubles, so an `Int` the code put and a `Long` the parser read compare equal. */
    private fun plain(value: Any?): Any? = when (value) {
        is JSONObject -> value.keys().asSequence().associateWith { plain(value.opt(it)) }
        is JSONArray -> (0 until value.length()).map { plain(value.opt(it)) }
        is Number -> value.toDouble()
        else -> value
    }
}
