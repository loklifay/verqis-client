package io.verqis.client.awg

import io.verqis.client.protocol.LiveChange
import io.verqis.client.util.GeoTables
import io.verqis.client.util.RuleLists
import java.io.File
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment

@RunWith(RobolectricTestRunner::class)
class PolicyDocumentTest {

    @Test
    fun `a new bypass set is a change of rules a running session takes`() {
        val running = JSONObject("""{"splitTunnelDefault":"bypassDpi","dpiBypass":{"tls":{"split":["1"]}}}""")
        val next = JSONObject("""{"splitTunnelDefault":"bypassDpi","dpiBypass":{"tls":{"split":["midsld"]}}}""")

        assertEquals(LiveChange(rules = true, apps = false), LiveChange.between(running, next, documents = DPI_LIVE_KEYS))
    }

    @Test
    fun `the service strategies, content and the flags reach the router`() {
        val config = JSONObject(
            """
            {
              "splitTunnelDefault": "bypass",
              "domainRules": [
                {"kind":"domain","value":"youtube.com","direction":"bypassDpi","profile":"youtube"}
              ],
              "dpiStrategies": {"youtube": {"tls": {"split": ["-1"], "fake": true}}},
              "dpiContent": [{"match":"stun","profile":"youtube"}],
              "dpiClimb": [{"tls": {"split": ["1"]}}],
              "dpiClimbMarks": ["mark"],
              "telegramRelay": true,
              "telegramFronting": ["front.example"],
              "telegramWorkers": ["relay.someone.workers.dev"],
              "telegramCommunity": ["shared.example"],
              "tunnelOnlyDns": true,
              "plainDnsNames": ["chatgpt.com"],
              "dnsRecords": [{"name":"api.stand.example","ipv4":"192.0.2.40"}],
              "plainResolvers": ["1.0.0.1"],
              "stunInTunnel": true,
              "stalledToTunnel": true
            }
            """.trimIndent()
        )

        val document = JSONObject(
            policyOf(RuntimeEnvironment.getApplication(), config, tunnelled = true).document
        )

        assertTrue(document.getJSONObject("dpiStrategies").has("youtube"))
        assertEquals("stun", document.getJSONArray("dpiContent").getJSONObject(0).getString("match"))
        assertEquals("mark", document.getJSONArray("dpiClimbMarks").getString(0))
        assertTrue(document.getBoolean("telegramRelay"))
        assertEquals("front.example", document.getJSONArray("telegramFronting").getString(0))
        assertEquals("relay.someone.workers.dev", document.getJSONArray("telegramWorkers").getString(0))
        assertEquals("shared.example", document.getJSONArray("telegramCommunity").getString(0))
        assertTrue(document.getBoolean("tunnelOnlyDns"))
        assertEquals("chatgpt.com", document.getJSONArray("plainDnsNames").getString(0))
        assertEquals("192.0.2.40", document.getJSONArray("dnsRecords").getJSONObject(0).getString("ipv4"))
        assertEquals("1.0.0.1", document.getJSONArray("plainResolvers").getString(0))
        assertTrue(document.getBoolean("stunInTunnel"))
        assertTrue(document.getBoolean("stalledToTunnel"))
    }

    /** The router narrows these itself. A rule lost here would send the whole range into the tunnel. */
    @Test
    fun `a connected local network reaches the router as its own kind`() {
        val config = JSONObject(
            """
            {
              "splitTunnelDefault": "tunnel",
              "domainRules": [{"kind":"connected","value":"192.168.0.0/16","direction":"bypass"}]
            }
            """.trimIndent()
        )

        val rule = JSONObject(policyOf(RuntimeEnvironment.getApplication(), config, tunnelled = true).document)
            .getJSONArray("rules").getJSONObject(0)

        assertEquals("connected", rule.getString("kind"))
        assertEquals("192.168.0.0/16", rule.getString("value"))
    }

    @Test
    fun `a policy that asked for none carries none`() {
        val config = JSONObject("""{"splitTunnelDefault": "tunnel"}""")

        val document = JSONObject(
            policyOf(RuntimeEnvironment.getApplication(), config, tunnelled = true).document
        )

        assertTrue(!document.has("dpiStrategies"))
        assertTrue(!document.has("dpiContent"))
        assertTrue(!document.has("telegramRelay"))
        assertTrue(!document.has("tunnelOnlyDns"))
        assertTrue(!document.has("plainDnsNames"))
        assertTrue(!document.has("dnsRecords"))
        assertTrue(!document.has("plainResolvers"))
        assertTrue(!document.has("stunInTunnel"))
        assertTrue(!document.has("stalledToTunnel"))
    }

    /** A session without a server asks the resolvers chosen for it, whichever way its names go. */
    @Test
    fun `where names are asked reaches the router of a session with a tunnel alone`() {
        val config = JSONObject(
            """
            {
              "splitTunnelDefault": "tunnel",
              "bypassLocalNetwork": true,
              "resolveBypassLocally": true,
              "resolverRules": [{"kind":"zone","value":"corp.example","resolver":"network"}]
            }
            """.trimIndent()
        )
        fun documentOf(tunnelled: Boolean) =
            JSONObject(policyOf(RuntimeEnvironment.getApplication(), config, tunnelled).document)

        val document = documentOf(tunnelled = true)
        assertEquals("network", document.getJSONArray("resolverRules").getJSONObject(0).getString("resolver"))
        assertTrue(document.getBoolean("resolveBypassLocally"))
        assertTrue(document.getBoolean("localNames"))

        val direct = documentOf(tunnelled = false)
        assertFalse(direct.has("resolverRules"))
        assertFalse(direct.has("resolveBypassLocally"))
        assertFalse(direct.has("localNames"))
    }

    /** A table that is not there is left out, so the router fails the session rather than drop the rule. */
    @Test
    fun `a provider's table reaches the router by its digest`() {
        val context = RuntimeEnvironment.getApplication()
        val present = "a".repeat(64)
        val absent = "b".repeat(64)
        val table = File(GeoTables.providerDirectory(context), "geoip-$present.dat")
        table.parentFile?.mkdirs()
        table.writeBytes(byteArrayOf(10, 0))
        val config = JSONObject(
            """
            {
              "splitTunnelDefault": "tunnel",
              "domainRules": [
                {"kind":"geoip","value":"ir","direction":"bypass","table":"$present"},
                {"kind":"geoip","value":"cu","direction":"bypass","table":"$absent"}
              ]
            }
            """.trimIndent()
        )

        val document = JSONObject(policyOf(context, config, tunnelled = true).document)

        val tables = document.getJSONObject("geoipTables")
        assertEquals(table.absolutePath, tables.getString(present))
        assertFalse(tables.has(absent))
        assertFalse(document.has("geoipPath"))
    }

    @Test
    fun `a category reads the device's own table and a provider's`() {
        val context = RuntimeEnvironment.getApplication()
        val digest = "9".repeat(64)
        val own = File(GeoTables.directory(context), "geosite.dat")
        val provided = File(GeoTables.providerDirectory(context), "geosite-$digest.dat")
        for (table in listOf(own, provided)) {
            table.parentFile?.mkdirs()
            table.writeBytes(byteArrayOf(10, 0))
        }
        val config = JSONObject(
            """
            {
              "splitTunnelDefault": "tunnel",
              "domainRules": [
                {"kind":"geosite","value":"youtube","direction":"bypass"},
                {"kind":"geosite","value":"ads","direction":"block","table":"$digest"}
              ]
            }
            """.trimIndent()
        )

        val policy = policyOf(context, config, tunnelled = true)
        val document = JSONObject(policy.document)

        assertTrue(policy.needsResolver)
        assertEquals(own.absolutePath, document.getString("geositePath"))
        assertEquals(provided.absolutePath, document.getJSONObject("geositeTables").getString(digest))
        assertFalse(document.has("geoipPath"))
    }

    @Test
    fun `a provider's table is found only under a well-formed name`() {
        val context = RuntimeEnvironment.getApplication()
        val digest = "c".repeat(64)
        File(GeoTables.providerDirectory(context), "geoip-$digest.dat").apply {
            parentFile?.mkdirs()
            writeBytes(byteArrayOf(10, 0))
        }

        assertTrue(GeoTables.providerTable(context, "geoip", digest) != null)
        assertTrue(GeoTables.providerTable(context, "geoip", digest.uppercase()) == null)
        assertTrue(GeoTables.providerTable(context, "geoip", "../geo/geoip") == null)
        assertTrue(GeoTables.providerTable(context, "other", digest) == null)
    }

    /** A list that is not there is left out, so the router fails the session rather than drop the rule. */
    @Test
    fun `a rule list reaches the router by its digest`() {
        val context = RuntimeEnvironment.getApplication()
        val present = "d".repeat(64)
        val absent = "e".repeat(64)
        val list = File(RuleLists.directory(context), "$present.list")
        list.parentFile?.mkdirs()
        list.writeText("#verqis-rule-list 1\n")
        val config = JSONObject(
            """
            {
              "splitTunnelDefault": "bypass",
              "domainRules": [
                {"kind":"list","value":"$present","direction":"tunnel"},
                {"kind":"list","value":"$absent","direction":"block"}
              ]
            }
            """.trimIndent()
        )

        val document = JSONObject(policyOf(context, config, tunnelled = true).document)

        val lists = document.getJSONObject("ruleLists")
        assertEquals(list.absolutePath, lists.getString(present))
        assertFalse(lists.has(absent))
    }

    @Test
    fun `a rule list is found only under a well-formed name`() {
        val context = RuntimeEnvironment.getApplication()
        val digest = "f".repeat(64)
        File(RuleLists.directory(context), "$digest.list").apply {
            parentFile?.mkdirs()
            writeText("#verqis-rule-list 1\n")
        }

        assertTrue(RuleLists.list(context, digest) != null)
        assertTrue(RuleLists.list(context, digest.uppercase()) == null)
        assertTrue(RuleLists.list(context, "../geo/geoip") == null)
    }

    @Test
    fun `a forgotten name is not taught to the next router, and the list stays when its last one goes`() {
        val config = JSONObject("""{"dpiAutoList": [{"name": "a.example"}, {"name": "b.example", "path": "4t"}, {"name": "a.example", "path": "6t"}]}""")
        val policy = policyOf(RuntimeEnvironment.getApplication(), config, tunnelled = false)
        fun names(policy: RouterPolicy) = JSONObject(policy.document).getJSONObject("auto").getJSONArray("names").toString()

        assertEquals("""[{"name":"b.example","path":"4t"}]""", names(policy.withoutAutoName("a.example")))
        assertEquals("[]", names(policy.withoutAutoName(null)))
    }
}
