package io.verqis.client.wireguard

import android.content.Context
import android.os.ParcelFileDescriptor
import io.verqis.client.protocol.ErrorCode
import io.verqis.client.protocol.InterfaceBuilder
import io.verqis.client.protocol.SessionState
import io.verqis.client.protocol.TunnelEngine
import io.verqis.client.protocol.TunnelStatistics
import io.verqis.client.util.AddressFamily
import io.verqis.client.util.Subnet
import io.verqis.client.util.parseAddress
import java.net.InetAddress
import java.net.UnknownHostException
import org.json.JSONException
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment

internal const val PRIVATE_KEY = "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8="
internal const val PUBLIC_KEY = "ICEiIyQlJicoKSorLC0uLzAxMjM0NTY3ODk6Ozw9Pj8="
internal val PRIVATE_HEX = (0 until 32).joinToString("") { "%02x".format(it) }
internal val PUBLIC_HEX = (32 until 64).joinToString("") { "%02x".format(it) }

/** A session's server data as the client writes it, with the scenarios' defaults. */
internal fun serverData(
    allowed: String = """["0.0.0.0/0"]""",
    clientIp: String = "10.8.1.2",
    extra: String = "",
): String = """{
    "client_ip": "$clientIp", "allowed_ips": $allowed, "hostName": " server.example ", "port": "51820",
    "client_priv_key": "$PRIVATE_KEY", "server_pub_key": "$PUBLIC_KEY"$extra
}"""

internal fun session(protocol: String = "wireguard", data: String = serverData(), extra: String = "") =
    JSONObject("""{"protocol": "$protocol", "${protocol}_config_data": $data$extra}""")

internal val AMNEZIA_SET = """, "isObfuscationEnabled": true, "Jc": "4", "Jmin": 40, "Jmax": "70", "S1": "20", "S2": "30",
    "S4": "12", "H1": "1", "H2": "2", "H3": "3", "H4": "4""""

@RunWith(RobolectricTestRunner::class)
class WireGuardConfigTest {

    private val context: Context = RuntimeEnvironment.getApplication()
    private var server: InetAddress = parseAddress("203.0.113.10")
    private val asked = mutableListOf<String>()

    private fun read(config: JSONObject, family: WireGuardFamily = WireGuardFamily.WIREGUARD) =
        WireGuardConfig.ofSession(config, family, "io.verqis.client") { host -> asked += host; server }

    private fun read(allowed: String, clientIp: String = "10.8.1.2", extra: String = "") =
        read(session(data = serverData(allowed, clientIp, extra)))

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
    fun `a name among the allowed addresses is a bad config`() {
        assertBadConfig("allowed_ips") { read("""["example.com/32"]""") }
    }

    @Test
    fun `a prefix longer than the family is a bad config`() {
        assertBadConfig("allowed_ips") { read("""["10.0.0.0/33"]""") }
    }

    @Test
    fun `an interface address with a leading zero is a bad config`() {
        assertBadConfig("client_ip") { read("""["0.0.0.0/0"]""", clientIp = "10.8.1.002") }
    }

    @Test
    fun `a default IPv4 route alone lets IPv6 pass by`() {
        assertTrue(read("""["0.0.0.0/0"]""").spec.allowBothFamilies)
    }

    @Test
    fun `both default routes keep both families inside`() {
        assertFalse(read("""["0.0.0.0/0", "::/0"]""").spec.allowBothFamilies)
    }

    @Test
    fun `a split of the server's own opens no family`() {
        assertFalse(read("""["10.0.0.0/8", "2001:db8::/32"]""").spec.allowBothFamilies)
    }

    @Test
    fun `a server cut out of the routes is led back into the tunnel`() {
        val config = read("""["0.0.0.0/1", "128.0.0.0/2"]""")

        assertTrue(config.spec.routes.any { it.include && it.subnet == Subnet.parse("203.0.113.10/32") })
        assertTrue("allowed_ip=203.0.113.10/32\n" in config.uapi)
    }

    @Test
    fun `a server the routes cover, or whose family has none, gets no route of its own`() {
        for (allowed in listOf("""["0.0.0.0/0"]""", """["::/0"]""")) {
            assertTrue(read(allowed).spec.routes.none { it.subnet.prefix == 32 })
        }
    }

    @Test
    fun `an IPv6 server cut out gets a route of its family`() {
        server = parseAddress("2001:db8::1")

        val config = read("""["2001:db8:1::/48"]""")

        assertTrue(config.spec.routes.any { it.include && it.subnet == Subnet.parse("2001:db8::1/128") })
    }

    @Test
    fun `a dual-stack access gives the interface both addresses`() {
        val config = read("""["0.0.0.0/0", "::/0"]""", clientIp = "10.8.1.2, fd12:3456:789a::a08:102")

        assertEquals(2, config.spec.addresses.size)
        assertEquals(1, config.spec.addresses.count { it.family == AddressFamily.IPV6 })
        assertEquals("10.8.1.2/32,fd12:3456:789a::a08:102/128", config.addressList)
    }

    @Test
    fun `a packet over IPv4 costs sixty`() {
        assertEquals(60, read("""["0.0.0.0/0"]""").spec.packetCost)
    }

    @Test
    fun `a packet over IPv6 costs eighty`() {
        server = parseAddress("2001:db8::1")

        assertEquals(80, read("""["0.0.0.0/0"]""").spec.packetCost)
    }

    @Test
    fun `AmneziaWG adds its S4 to the cost`() {
        assertEquals(72, read("""["0.0.0.0/0"]""", extra = AMNEZIA_SET).spec.packetCost)
        assertEquals(60, read("""["0.0.0.0/0"]""", extra = AMNEZIA_SET.replace("\"S4\": \"12\"", "\"S4\": \"0\"")).spec.packetCost)
    }

    @Test
    fun `the server is looked up by its own name, trimmed, and a name that does not resolve is named so`() {
        read("""["0.0.0.0/0"]""")
        assertEquals(listOf("server.example"), asked)

        try {
            WireGuardConfig.ofSession(session(), WireGuardFamily.WIREGUARD, "io.verqis.client") {
                throw UnknownHostException("nothing answered")
            }
            fail("read")
        } catch (e: UnknownHostException) {
            assertEquals(ErrorCode.SERVER_UNRESOLVED, ErrorCode.of(e))
        }
    }

    @Test
    fun `missing server data, addresses or routes are a bad config`() {
        assertBadConfig { read(JSONObject("""{"protocol": "wireguard"}""")) }
        assertBadConfig { read(session(data = serverData().replace("\"client_ip\": \"10.8.1.2\",", ""))) }
        assertBadConfig { read(session(data = serverData().replace("\"allowed_ips\": [\"0.0.0.0/0\"],", ""))) }
        assertBadConfig("port") { read(session(data = serverData().replace("\"51820\"", "\"fast\""))) }
    }

    @Test
    fun `the size is automatic unless the server names one, and a negative one is a bad config`() {
        assertEquals(0, read("""["0.0.0.0/0"]""").spec.mtu)
        assertEquals(0, read("""["0.0.0.0/0"]""", extra = """, "mtu": """"").spec.mtu)
        assertEquals(1380, read("""["0.0.0.0/0"]""", extra = """, "mtu": " 1380 """").spec.mtu)
        assertBadConfig { read("""["0.0.0.0/0"]""", extra = """, "mtu": "-1"""") }
        assertTrue(read("""["0.0.0.0/0"]""").spec.blocking)
    }

    @Test
    fun `a server that splits the traffic keeps the site lists out`() {
        val sites = """, "splitTunnelType": 1, "splitTunnelSites": ["198.51.100.0/24"]"""

        val split = read(session(data = serverData("""["10.0.0.0/8"]"""), extra = sites))
        val whole = read(session(data = serverData("""["0.0.0.0/0"]"""), extra = sites))

        assertTrue(split.serverSplits)
        assertTrue(split.spec.routes.none { it.subnet == Subnet.parse("198.51.100.0/24") })
        assertFalse(whole.serverSplits)
        assertTrue(whole.spec.routes.any { it.include && it.subnet == Subnet.parse("198.51.100.0/24") })
    }

    @Test
    fun `the steps after the server run in their order`() {
        val config = session(extra = """, "dns1": "not-a-resolver", "splitTunnelType": 7""")

        assertBadConfig("dns1") { read(config) }
    }

    @Test
    fun `multicast and broadcast leave the tunnel when the local network is bypassed`() {
        val local = """, "localNetworks": ["192.168.0.0/16", "224.0.0.0/24", "239.0.0.0/8", "255.255.255.255/32", "ff02::/16"]"""

        val bypassed = read(session(extra = """, "bypassLocalNetwork": true$local"""))
        val kept = read(session(extra = """, "bypassLocalNetwork": false$local"""))

        assertEquals(
            listOf("224.0.0.0/24", "239.0.0.0/8", "255.255.255.255/32").map(Subnet::parse),
            bypassed.spec.routes.filterNot { it.include }.map { it.subnet }
        )
        assertTrue(kept.spec.routes.all { it.include })
    }

    @Test
    fun `an AmneziaWG server writes every line in the router's order`() {
        val extra = AMNEZIA_SET + """, "I1": "<b 0x01>", "RandomTrailers": "on", "psk_key": "$PUBLIC_KEY",
            "persistent_keep_alive": "25""""

        val config = read(session("awg", serverData(extra = extra)), WireGuardFamily.AWG)

        assertEquals(
            listOf(
                "private_key=$PRIVATE_HEX", "jc=4", "jmin=40", "jmax=70", "s1=20", "s2=30", "s4=12",
                "h1=1", "h2=2", "h3=3", "h4=4", "i1=<b 0x01>", "random_trailers=1", "replace_peers=true",
                "public_key=$PUBLIC_HEX", "allowed_ip=0.0.0.0/0", "endpoint=203.0.113.10:51820",
                "persistent_keepalive_interval=25", "preshared_key=$PUBLIC_HEX",
            ).joinToString("") { "$it\n" },
            config.uapi
        )
    }

    @Test
    fun `the optional AmneziaWG lines follow the headers, each trimmed`() {
        val extra = AMNEZIA_SET + """, "S3": " 5 ", "H1": " 100-200 ", "I2": " <r 4> ", "HeaderProtectionKey": " $PUBLIC_KEY ",
            "ContentPaddingAddition": " 0-16 ", "RekeyAfterTime": "120", "RekeyTimeout": "5", "RejectAfterTime": "180",
            "KeepaliveTimeout": "10", "MaxHandshakeAttempts": "3", "RandomTrailers": "no", "DisableCookies": " Yes """"

        val lines = read(session("awg", serverData(extra = extra)), WireGuardFamily.AWG).uapi.lines()

        val tail = listOf(
            "s3=5", "s4=12", "h1=100-200", "h2=2", "h3=3", "h4=4", "i2= <r 4> ", "header_protection_key=$PUBLIC_HEX",
            "content_padding_addition=0-16", "rekey_after_time=120", "rekey_timeout=5", "reject_after_time=180",
            "keepalive_timeout=10", "max_handshake_attempts=3", "random_trailers=0", "disable_cookies=1", "replace_peers=true",
        )
        assertEquals(tail, lines.subList(lines.indexOf("s3=5"), lines.indexOf("replace_peers=true") + 1))
    }

    @Test
    fun `cookies stay on where the flag says off`() {
        val config = read(session("awg", serverData(extra = AMNEZIA_SET + """, "DisableCookies": "off"""")), WireGuardFamily.AWG)

        assertTrue("disable_cookies=0\n" in config.uapi)
    }

    @Test
    fun `a keepalive of zero writes no interval`() {
        val config = read(session(data = serverData(extra = """, "persistent_keep_alive": "0"""")))

        assertFalse("persistent_keepalive_interval" in config.uapi)
    }

    @Test
    fun `an AmneziaWG server missing a header is a bad config before anything is raised`() {
        val extra = AMNEZIA_SET.replace(""", "H3": "3"""", "")

        assertBadConfig("H3") { read(session("awg", serverData(extra = extra)), WireGuardFamily.AWG) }
    }

    @Test
    fun `plain WireGuard writes no AmneziaWG line even where the data has them`() {
        val extra = AMNEZIA_SET.replace(""""isObfuscationEnabled": true, """, "")

        val config = read(session(data = serverData(extra = extra)))

        assertTrue(config.uapi.lines().none { it.startsWith("jc=") || it.startsWith("h1=") || it.startsWith("s4=") })
        assertEquals(60, config.spec.packetCost)
    }

    @Test
    fun `AmneziaWG is always obfuscated and WireGuard by its flag, as on the desktop`() {
        val file = JSONObject(
            checkNotNull(javaClass.classLoader?.getResource("wireguard_obfuscation_cases.json")) {
                "the cases are not on the test classpath"
            }.readText()
        )
        val cases = file.getJSONArray("cases")
        assertTrue("no cases in the file", cases.length() > 0)

        for (index in 0 until cases.length()) {
            val testCase = cases.getJSONObject(index)
            val protocol = testCase.getString("protocol")
            val data = JSONObject(file.getJSONObject("data").toString())
            if (testCase.has("isObfuscationEnabled")) data.put("isObfuscationEnabled", testCase.getBoolean("isObfuscationEnabled"))
            val family = checkNotNull(WireGuardFamily.of(protocol))

            val config = read(JSONObject().put("protocol", protocol).put(family.dataKey, data), family)

            assertEquals(testCase.getString("name"), testCase.getBoolean("obfuscated"), "jc=4" in config.uapi.lines())
        }
    }

    @Test
    fun `numbers that do not read are a bad config naming the field`() {
        assertBadConfig("mtu") { read(session(data = serverData(extra = """, "mtu": "abc""""))) }
        assertBadConfig("Jc") { read(session(data = serverData(extra = AMNEZIA_SET.replace("\"Jc\": \"4\"", "\"Jc\": \"4x\"")))) }
        assertBadConfig("S4") { read(session(data = serverData(extra = AMNEZIA_SET.replace("\"S4\": \"12\"", "\"S4\": 1.5")))) }
    }

    @Test
    fun `a number of any engine's data reads the same way`() {
        val data = JSONObject("""{"mtu": "x", "port": 7, "empty": "", "none": null}""")

        assertBadConfig("local_config_data.mtu") { data.optionalInt("mtu", "local_config_data.mtu") }
        assertEquals(7, data.optionalInt("port"))
        assertNull(data.optionalInt("empty"))
        assertNull(data.optionalInt("none"))
        assertNull(data.optionalInt("absent"))
        assertBadConfig("absent") { data.requiredInt("absent") }
    }

    @Test
    fun `numbers are trimmed`() {
        val config = read(session(data = serverData(extra = AMNEZIA_SET.replace("\"Jc\": \"4\"", "\"Jc\": \" 4 \""))))

        assertTrue("jc=4\n" in config.uapi)
    }

    @Test
    fun `a key that is not base64 is a bad config`() {
        assertBadConfig("client_priv_key") {
            read(session(data = serverData().replace(PRIVATE_KEY, "***")))
        }
        assertBadConfig("psk_key") { read(session(data = serverData(extra = """, "psk_key": "%%"""")))}
    }

    @Test
    fun `a key may carry line breaks and spaces`() {
        val wrapped = PRIVATE_KEY.substring(0, 20) + "\\n " + PRIVATE_KEY.substring(20)

        val config = read(session(data = serverData().replace(PRIVATE_KEY, wrapped)))

        assertTrue(config.uapi.startsWith("private_key=$PRIVATE_HEX\n"))
    }

    @Test
    fun `an allowed address that is not a string is a bad config`() {
        assertBadConfig { read("[1]") }
    }

    @Test
    fun `the peer's routes are the allowed addresses as written, with the server's added`() {
        val config = read("""["::/0", "0.0.0.0/1", "128.0.0.0/2", "0.0.0.0/1"]""")

        assertEquals(
            listOf("::/0", "0.0.0.0/1", "128.0.0.0/2", "203.0.113.10/32"),
            config.uapi.lines().filter { it.startsWith("allowed_ip=") }.map { it.removePrefix("allowed_ip=") }
        )
    }

    @Test
    fun `an IPv6 endpoint is bracketed`() {
        server = parseAddress("2001:db8::1")

        assertTrue("endpoint=[2001:db8::1]:51820\n" in read("""["0.0.0.0/0"]""").uapi)
    }

    @Test
    fun `a first hop is read by the same rules without the session's lists`() {
        val config = JSONObject(
            """{"protocol": "xray", "splitTunnelType": 1, "splitTunnelSites": ["198.51.100.0/24"], "dns1": "1.1.1.1",
            "clientEntry": {"protocol": "AWG", "awg_config_data": ${serverData(extra = AMNEZIA_SET + """, "mtu": "1380"""")},
            "door": {"port": "10808", "user": "u", "password": "p"}}}"""
        )

        val entry = ClientEntry.of(config) as ClientEntry.WireGuard
        val hop = WireGuardConfig.ofFirstHop(entry) { server }

        assertEquals(WireGuardFamily.AWG, entry.family)
        assertEquals(Door(10808, "u", "p"), entry.door)
        assertEquals("127.0.0.1:10808", entry.door?.address)
        assertEquals(1380, hop.spec.mtu)
        assertTrue(hop.spec.resolvers.isEmpty())
        assertTrue(hop.spec.routes.none { it.subnet == Subnet.parse("198.51.100.0/24") })
        assertTrue("jc=4\n" in hop.uapi)
    }

    @Test
    fun `a WireGuard first hop is obfuscated only by its flag`() {
        val config = JSONObject(
            """{"clientEntry": {"protocol": "wireguard", "wireguard_config_data": ${serverData(extra = AMNEZIA_SET.replace("true", "false"))}}}"""
        )

        val hop = WireGuardConfig.ofFirstHop(ClientEntry.of(config) as ClientEntry.WireGuard) { server }

        assertFalse("jc=" in hop.uapi)
    }

    @Test
    fun `another protocol, or a first hop without its data, is no first hop`() {
        assertNull(ClientEntry.of(JSONObject("""{"clientEntry": {"protocol": "ikev2"}}""")))
        assertNull(ClientEntry.of(JSONObject("""{"clientEntry": {"protocol": "awg"}}""")))
        assertNull(ClientEntry.of(JSONObject("""{"clientEntry": {"protocol": "xray", "xray_config_data": {"config": "{}"}}}""")))
        assertNull(ClientEntry.of(JSONObject("{}")))
    }

    @Test
    fun `a server before the first hop that cannot be read is an error, not a shorter chain`() {
        assertThrows(JSONException::class.java) {
            ClientEntry.of(
                JSONObject(
                    """{"clientEntry": {"protocol": "wireguard", "wireguard_config_data": ${serverData()},
                    "clientEntry": {"protocol": "ikev2"}}}"""
                )
            )
        }
    }

    @Test
    fun `an XRay first hop with a door carries its document`() {
        val entry = ClientEntry.of(
            JSONObject(
                """{"clientEntry": {"protocol": "xray", "xray_config_data": {"config": "{\"outbounds\": []}"},
                "door": {"port": 10808, "user": "u", "password": "p"}}}"""
            )
        )

        assertEquals("""{"outbounds": []}""", (entry as ClientEntry.Xray).document)
        assertEquals(Door(10808, "u", "p"), entry.door)
    }

    @Test
    fun `a door missing a field or with a port that does not read is a bad config`() {
        assertBadConfig {
            ClientEntry.of(JSONObject("""{"clientEntry": {"protocol": "xray", "xray_config_data": {"config": "{}"}, "door": {"port": 1}}}"""))
        }
        assertBadConfig("door.port") {
            ClientEntry.of(
                JSONObject(
                    """{"clientEntry": {"protocol": "xray", "xray_config_data": {"config": "{}"},
                    "door": {"port": "x", "user": "u", "password": "p"}}}"""
                )
            )
        }
    }

    @Test
    fun `a bad first hop is a bad config`() {
        val entry = ClientEntry.of(
            JSONObject("""{"clientEntry": {"protocol": "wireguard", "wireguard_config_data": ${serverData("""["10.0.0.0/33"]""")}}}""")
        ) as ClientEntry.WireGuard

        assertBadConfig("allowed_ips") { WireGuardConfig.ofFirstHop(entry) { server } }
    }

    private val following = """
        "bypassLocalNetwork": true,
        "localNetworks": ["10.0.0.0/8", "10.50.0.0/16", "169.254.0.0/16", "192.168.0.0/16"],
        "connectedLocalNetworks": ["10.0.0.0/8", "192.168.0.0/16"],
        "localNetworkRoutes": [{"network": "10.50.0.0/16", "gateway": "192.168.10.1"}]
    """

    private val byRoutes = """, $following, "splitTunnelType": 2, "splitTunnelSites": ["169.254.0.0/16"]"""

    private val byRules = """, $following, "splitTunnelType": 0, "splitTunnelSites": [],
        "domainRules": [
            {"direction": "bypass", "kind": "ip", "value": "169.254.0.0/16"},
            {"direction": "bypass", "kind": "connected", "value": "10.0.0.0/8"},
            {"direction": "bypass", "kind": "connected", "value": "192.168.0.0/16"},
            {"direction": "bypass", "kind": "connected", "value": "10.50.0.0/16"}
        ]"""

    private val engine = SpecEngine().apply {
        initialize(context, SessionState()) { }
        inputs.linkMtu = 1500
    }

    private fun exclusionsOn(config: WireGuardConfig, vararg underlay: String): Set<Subnet> {
        engine.setUnderlayAddresses(underlay.map(Subnet::parse))
        return Recording().also { engine.configure(it, config.spec) }.exclusions.toSet()
    }

    @Test
    fun `followed networks leave the tunnel as far as the network holds them`() {
        assertEquals(
            setOf("169.254.0.0/16", "192.168.1.0/24", "10.50.0.0/16").map(Subnet::parse).toSet(),
            exclusionsOn(read(session(extra = byRoutes)), "192.168.1.23/24", "fe80::1/64")
        )
    }

    @Test
    fun `a gateway network leaves the tunnel on any network`() {
        assertEquals(
            setOf("169.254.0.0/16", "10.50.0.0/16").map(Subnet::parse).toSet(),
            exclusionsOn(read(session(extra = byRoutes)))
        )
    }

    @Test
    fun `under the classifier's rules the interface leaves nothing out`() {
        val config = read(session(extra = byRules))

        assertTrue(exclusionsOn(config, "192.168.1.23/24").isEmpty())
        assertEquals(listOf(Subnet.parse("10.50.0.0/16")), config.spec.followed?.gateways)
    }

    @Test
    fun `one parsed config is built again on the next network without a second lookup`() {
        val config = read(session(extra = byRoutes))
        exclusionsOn(config, "192.168.1.23/24")

        assertEquals(
            setOf("169.254.0.0/16", "10.20.0.0/16", "10.50.0.0/16").map(Subnet::parse).toSet(),
            exclusionsOn(config, "10.20.0.5/16")
        )
        assertEquals(1, asked.size)
    }

    @Test
    fun `the local networks move only when what is left out does`() {
        val config = read(session(extra = byRoutes))
        exclusionsOn(config, "192.168.1.23/24")

        engine.setUnderlayAddresses(listOf(Subnet.parse("192.168.1.99/24")))
        assertFalse(engine.localNetworksMoved())

        engine.setUnderlayAddresses(listOf(Subnet.parse("10.20.0.5/16")))
        assertTrue(engine.localNetworksMoved())

        engine.configure(Recording(), config.spec)
        assertFalse(engine.localNetworksMoved())
    }

    @Test
    fun `under the classifier's rules the local networks never move`() {
        exclusionsOn(read(session(extra = byRules)), "192.168.1.23/24")

        engine.setUnderlayAddresses(listOf(Subnet.parse("10.20.0.5/16")))

        assertFalse(engine.localNetworksMoved())
    }

    @Test
    fun `a split of the server's own is not a bad config of the site lists`() {
        val config = read(session(data = serverData("""["10.0.0.0/8"]"""), extra = byRoutes))

        assertTrue(config.serverSplits)
        assertFalse(config.spec.routesDecideFollowed)
    }
}

/** An engine that only configures, for what the base builds from a read config. */
private class SpecEngine : TunnelEngine() {
    override fun onInitialize(context: Context) {}
    override fun sample() = TunnelStatistics.EMPTY
    override suspend fun startTunnel(config: JSONObject, builder: InterfaceBuilder, protect: (Int) -> Boolean) {}
    override fun stop() {}
    override suspend fun restartTunnel(builder: InterfaceBuilder, protect: (Int) -> Boolean) {}
}

private class Recording : InterfaceBuilder {
    val exclusions = mutableListOf<Subnet>()
    override fun setSession(name: String) {}
    override fun addAddress(address: InetAddress, prefix: Int) {}
    override fun addDnsServer(address: InetAddress) {}
    override fun addRoute(address: InetAddress, prefix: Int) {}
    override fun excludeRoute(address: InetAddress, prefix: Int) {
        exclusions += Subnet.of(address, prefix)
    }
    override fun addAllowedApplication(packageName: String) {}
    override fun addDisallowedApplication(packageName: String) {}
    override fun setMtu(mtu: Int) {}
    override fun allowFamily(family: Int) {}
    override fun setBlocking(blocking: Boolean) {}
    override fun setUnderlyingNetworks(networks: Array<android.net.Network>?) {}
    override fun setMetered(metered: Boolean) {}
    override fun establish(): ParcelFileDescriptor? = null
}
