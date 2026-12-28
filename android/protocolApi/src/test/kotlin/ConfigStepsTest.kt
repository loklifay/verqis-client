package io.verqis.client.protocol

import io.verqis.client.util.Log
import io.verqis.client.util.parseAddress
import org.json.JSONException
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.shadows.ShadowLog

@RunWith(RobolectricTestRunner::class)
class ConfigStepsTest {

    private fun builder() = InterfaceSpec.Builder(blocking = true, mtu = 0).addAddress(subnet("10.8.0.2/32"))

    private fun spec(config: String, sitesForbidden: Boolean = false): InterfaceSpec {
        val json = JSONObject(config)
        return builder().globalRoutes()
            .resolversFrom(json)
            .sitesFrom(json, sitesForbidden)
            .followedNetworksFrom(json, sitesForbidden)
            .appsFrom(json, OWN_PACKAGE)
            .build()
    }

    private fun failureOf(config: String): Exception {
        try {
            spec(config)
        } catch (e: BadConfigException) {
            return e
        } catch (e: JSONException) {
            return e
        }
        fail("built")
        error("unreachable")
    }

    private fun assertBadConfig(config: String, field: String) {
        val failure = failureOf(config)
        assertTrue(failure.toString(), failure is BadConfigException && field in failure.message.orEmpty())
        assertEquals(ErrorCode.INVALID_CONFIG, ErrorCode.of(failure))
    }

    private fun assertJsonError(config: String) {
        val failure = failureOf(config)
        assertTrue(failure.toString(), failure is JSONException)
        assertEquals(ErrorCode.INVALID_CONFIG, ErrorCode.of(failure))
    }

    @Test
    fun `no server resolvers is an empty list`() {
        assertEquals(emptyList<String>(), serverResolvers(JSONObject("{}")))
    }

    @Test
    fun `blank server resolvers are skipped and the order kept`() {
        val config = JSONObject("""{"serverResolvers": ["tls://9.9.9.9", " ", "https://1.1.1.1/dns-query"]}""")

        assertEquals(listOf("tls://9.9.9.9", "https://1.1.1.1/dns-query"), serverResolvers(config))
    }

    @Test
    fun `an unknown split mode or blocking network is a bad config`() {
        assertBadConfig("""{"splitTunnelType": 3, "splitTunnelSites": []}""", "splitTunnelType")
        assertBadConfig("""{"appSplitTunnelType": 7, "splitTunnelApps": []}""", "appSplitTunnelType")
        assertBadConfig("""{"blockedApps": ["org.example.game"], "blockedAppsOn": {"org.example.game": "satellite"}}""", "blockedAppsOn")
    }

    @Test
    fun `a split mode without its list is a JSON error`() {
        assertJsonError("""{"splitTunnelType": 1}""")
        assertJsonError("""{"appSplitTunnelType": 1}""")
    }

    @Test
    fun `an unreadable site is a bad config naming its field`() {
        assertBadConfig("""{"splitTunnelType": 1, "splitTunnelSites": ["10.0.0.0/abc"]}""", "splitTunnelSites")
    }

    @Test
    fun `a site that is not a string is a JSON error`() {
        assertJsonError("""{"splitTunnelType": 2, "splitTunnelSites": ["10.0.0.0/8", 42]}""")
    }

    @Test
    fun `a blank resolver is unset and a bad one names its field`() {
        assertEquals(listOf(parseAddress("1.1.1.1")), spec("""{"dns1": "  ", "dns2": "1.1.1.1"}""").resolvers)
        assertBadConfig("""{"dns1": "1.1.1.300"}""", "dns1")
    }

    @Test
    fun `a resolver given by name is a bad config without a lookup`() {
        assertBadConfig("""{"dns2": "dns.example"}""", "dns2")
    }

    @Test
    fun `interface addresses are read from a comma-separated list`() {
        assertEquals(
            listOf(subnet("10.8.1.2/32"), subnet("fd42::2/128")),
            commaSeparatedSubnets("client_ip", "10.8.1.2/32, fd42::2/128")
        )
        try {
            commaSeparatedSubnets("client_ip", "10.8.1.2/33x")
            fail("parsed")
        } catch (e: BadConfigException) {
            assertTrue("client_ip" in e.message.orEmpty())
        }
    }

    @Test
    fun `allowed addresses are trimmed and an unreadable one names its field`() {
        assertEquals(listOf(subnet("10.0.0.0/8")), subnetEntries("allowed_ips", listOf(" 10.0.0.0/8 ")))
        try {
            subnetEntries("allowed_ips", listOf("10.0.0.0/8", "nonsense"))
            fail("parsed")
        } catch (e: BadConfigException) {
            assertTrue("allowed_ips" in e.message.orEmpty())
        }
    }

    @Test
    fun `local multicast and broadcast leave the tunnel`() {
        val networks = """["192.168.0.0/16", "224.0.0.0/4", "255.255.255.255/32", "ff02::/16"]"""

        val bypassing = spec("""{"bypassLocalNetwork": true, "localNetworks": $networks}""").routes
        val tunnelled = spec("""{"bypassLocalNetwork": false, "localNetworks": $networks}""").routes

        assertEquals(excluded("224.0.0.0/4", "255.255.255.255/32"), bypassing.filterNot { it.include })
        assertEquals(included("0.0.0.0/0", "2000::/3"), tunnelled)
    }

    @Test
    fun `every multicast network leaves the tunnel, IPv6 ones excepted`() {
        val networks = """["192.168.0.0/16", "224.0.0.0/24", "239.0.0.0/8", "255.255.255.255/32", "ff02::/16"]"""

        val bypassing = spec("""{"bypassLocalNetwork": true, "localNetworks": $networks}""").routes
        val tunnelled = spec("""{"bypassLocalNetwork": false, "localNetworks": $networks}""").routes

        assertEquals(
            excluded("224.0.0.0/24", "239.0.0.0/8", "255.255.255.255/32").toSet(),
            bypassing.filterNot { it.include }.toSet()
        )
        assertTrue(tunnelled.all { it.include })
    }

    @Test
    fun `an unreadable local network is a bad config`() {
        assertBadConfig("""{"bypassLocalNetwork": true, "localNetworks": ["nonsense"]}""", "localNetworks")
    }

    @Test
    fun `forbidden site lists are skipped but the local broadcast still leaves`() {
        ShadowLog.clear()
        val config = """{"splitTunnelType": 2, "splitTunnelSites": ["192.168.5.0/24"],
            "bypassLocalNetwork": true, "localNetworks": ["224.0.0.0/4"]}"""

        val routes = spec(config, sitesForbidden = true).routes
        Log.flush()

        assertEquals(excluded("224.0.0.0/4"), routes.filterNot { it.include })
        assertTrue(routes.none { it.subnet == subnet("192.168.5.0/24") })
        assertTrue(ShadowLog.getLogsForTag("SessionConfig").any { it.type == android.util.Log.INFO })
    }

    private val followed = """"bypassLocalNetwork": true, "connectedLocalNetworks": ["192.168.0.0/16"]"""

    @Test
    fun `routes decide the followed networks only under an exclude list without connected rules`() {
        val excluding = """{$followed, "splitTunnelType": 2, "splitTunnelSites": []}"""
        val ruled = """{$followed, "splitTunnelType": 2, "splitTunnelSites": [],
            "domainRules": [{"kind": "ip", "value": "1.1.1.1"}, {"kind": "connected", "value": "10.0.0.0/8"}]}"""
        val including = """{$followed, "splitTunnelType": 1, "splitTunnelSites": ["10.0.0.0/8"]}"""

        assertTrue(spec(excluding).routesDecideFollowed)
        assertFalse(spec(excluding, sitesForbidden = true).routesDecideFollowed)
        assertFalse(spec(ruled).routesDecideFollowed)
        assertFalse(spec(including).routesDecideFollowed)
        assertEquals(listOf(subnet("192.168.0.0/16")), spec(including).followed?.candidates)
    }

    @Test
    fun `the app lists keep the own app in and take the blocked ones`() {
        val built = spec("""{"appSplitTunnelType": 1, "splitTunnelApps": ["org.example.browser"],
            "blockedApps": ["org.example.game"]}""")

        assertEquals(setOf("org.example.browser", "org.example.game", OWN_PACKAGE), built.includedApps)
        assertEquals(setOf("org.example.game"), built.blockedApps)
    }

    @Test
    fun `a blocked app keeps the one network it is blocked on, and one not named is blocked on all`() {
        val built = spec("""{"appSplitTunnelType": 2, "splitTunnelApps": [],
            "blockedApps": ["org.example.game", "org.example.video"],
            "blockedAppsOn": {"org.example.game": "cellular", "org.example.other": "wifi"}}""")

        assertEquals(setOf("org.example.game", "org.example.video"), built.blockedApps)
        assertEquals(mapOf("org.example.game" to BlockedOn.CELLULAR), built.blockedOn)
    }

    @Test
    fun `apps installed after the moment are blocked only where the interface takes every app in`() {
        val excluding = spec("""{"appSplitTunnelType": 2, "splitTunnelApps": ["org.example.browser"],
            "blockNewAppsSince": 1700000000000}""")
        val including = spec("""{"appSplitTunnelType": 1, "splitTunnelApps": ["org.example.browser"],
            "blockNewAppsSince": 1700000000000}""")

        assertEquals(1_700_000_000_000L, excluding.blocked.newSince)
        assertNull(including.blocked.newSince)
        assertNull(spec("""{"appSplitTunnelType": 0}""").blocked.newSince)
    }

    @Test
    fun `a failed app step leaves the builder as it was`() {
        val builder = builder().globalRoutes()
        try {
            builder.appsFrom(JSONObject("""{"appSplitTunnelType": 9, "blockedApps": ["org.example.game"]}"""), OWN_PACKAGE)
            fail("read")
        } catch (e: BadConfigException) {
            assertTrue(builder.build().blockedApps.isEmpty())
        }
    }
}
