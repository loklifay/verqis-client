package io.verqis.client.protocol

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class LiveChangeTest {

    private fun config(
        rules: String = """[{"kind":"zone","value":"example.ru","direction":"bypass"}]""",
        apps: String = """["org.example.bank"]""",
        mtu: String = "1280",
        digest: String = "a",
        host: String = "a.example"
    ) = JSONObject(
        """
        {
          "protocol": "awg",
          "hostName": "$host",
          "sessionServerId": "$host",
          "awg_config_data": {"mtu": "$mtu"},
          "domainRules": $rules,
          "splitTunnelDefault": "tunnel",
          "appSplitTunnelType": 2,
          "splitTunnelApps": $apps,
          "sessionConfigDigest": "$digest"
        }
        """
    )

    @Test
    fun `new rules are a change of rules alone`() {
        assertEquals(
            LiveChange(rules = true, apps = false),
            LiveChange.between(config(), config(rules = "[]", digest = "b"))
        )
    }

    @Test
    fun `new applications are a change of applications alone`() {
        assertEquals(
            LiveChange(rules = false, apps = true),
            LiveChange.between(config(), config(apps = """["org.example.chat"]""", digest = "b"))
        )
    }

    @Test
    fun `a blocked app's network is a change of applications alone`() {
        val blocked = config().put("blockedApps", JSONArray(listOf("org.example.game")))
        assertEquals(
            LiveChange(rules = false, apps = true),
            LiveChange.between(blocked, JSONObject(blocked.toString()).put("blockedAppsOn", JSONObject("""{"org.example.game":"cellular"}""")))
        )
    }

    @Test
    fun `blocking new apps is a change of applications alone`() {
        assertEquals(
            LiveChange(rules = false, apps = true),
            LiveChange.between(config(), config().put(BlockedApps.NEW_SINCE_KEY, 1_700_000_000_000L))
        )
    }

    @Test
    fun `a blocked app paused is taken without a new interface`() {
        val blocked = config().put("blockedApps", JSONArray(listOf("org.example.game")))
        assertEquals(
            LiveChange(rules = false, apps = false),
            LiveChange.between(blocked, JSONObject(blocked.toString()).put(AppPauses.CONFIG_KEY, JSONObject().put("org.example.game", 1L)))
        )
    }

    @Test
    fun `the notices of refused apps change nothing the engine holds`() {
        assertEquals(
            LiveChange(rules = false, apps = false),
            LiveChange.between(config(), config().put("blockedAppsNotify", true))
        )
    }

    @Test
    fun `the notification's settings change nothing the engine holds`() {
        val changed = config()
            .put("quietNotification", true)
            .put("anonymousNotification", true)
            .put("hiddenOnLockScreen", true)
            .put("notificationParts", JSONObject().put("ping", false))
        assertEquals(LiveChange(rules = false, apps = false), LiveChange.between(config(), changed))
    }

    @Test
    fun `a new name of the same server changes nothing the engine holds`() {
        assertEquals(
            LiveChange(rules = false, apps = false),
            LiveChange.between(config().put("description", "Amsterdam"), config(digest = "b").put("description", "Home"))
        )
    }

    @Test
    fun `another server under the same engine is a change of server`() {
        assertEquals(
            LiveChange(rules = false, apps = false, server = true),
            LiveChange.between(config(), config(host = "b.example", digest = "b"))
        )
    }

    @Test
    fun `an engine's own data counts as the server where the engine says so`() {
        assertEquals(
            LiveChange(rules = false, apps = false, server = true),
            LiveChange.between(config(), config(mtu = "1420", digest = "b"), servers = listOf("awg_config_data"))
        )
    }

    @Test
    fun `another band or cover is a change of extras alone`() {
        val banded = config().put("portHopping", JSONObject("""{"from":51000,"to":51100}"""))
        assertEquals(
            LiveChange(rules = false, apps = false, extras = true),
            LiveChange.between(banded, config().put("portHopping", JSONObject("""{"from":40000,"to":40100}""")))
        )
        assertEquals(
            LiveChange(rules = false, apps = false, extras = true),
            LiveChange.between(banded, JSONObject(banded.toString()).put("trafficCover", JSONObject("""{"mode":"quiet"}""")))
        )
    }

    @Test
    fun `the names a server catches in the open go with the server`() {
        assertEquals(
            LiveChange(rules = false, apps = false, server = true),
            LiveChange.between(config(), config().put("plainDnsNames", JSONArray(listOf("chatgpt.com"))))
        )
    }

    @Test
    fun `another post-quantum peer goes with the server`() {
        assertEquals(
            LiveChange(rules = false, apps = false, server = true),
            LiveChange.between(
                config().put("pqPsk", JSONObject("""{"address":"10.8.1.1","port":8443}""")),
                config(host = "b.example", digest = "b").put("pqPsk", JSONObject("""{"address":"10.9.0.1","port":8443}"""))
            )
        )
    }

    @Test
    fun `the tunnel network the LAN bypass keeps goes with the server`() {
        assertEquals(
            LiveChange(rules = false, apps = false, server = true),
            LiveChange.between(
                config().put("tunnelSubnets", JSONArray(listOf("10.8.1.0/24"))).put("keptResolvers", JSONArray()),
                config(host = "b.example", digest = "b")
                    .put("tunnelSubnets", JSONArray(listOf("10.9.0.0/24")))
                    .put("keptResolvers", JSONArray(listOf("172.29.172.254/32")))
            )
        )
    }

    @Test
    fun `the servers of networks are no change to the engine`() {
        val rules = JSONArray("""[{"transport":"wifi","config":{"sessionServerId":"b.example"}}]""")
        val carried = config(host = "b.example", digest = "b")
            .put("networkServers", rules)
            .put("networkBase", JSONObject().put("sessionServerId", "a.example"))
        assertEquals(
            LiveChange(rules = false, apps = false, server = true),
            LiveChange.between(config().put("networkServers", rules), carried)
        )
    }

    @Test
    fun `the way in a fallback named is no change to the engine`() {
        assertEquals(
            LiveChange(rules = false, apps = false),
            LiveChange.between(config().put("sessionVariant", "a|amnezia-awg|"), config())
        )
    }

    @Test
    fun `the terms the window fixed are no change to the engine`() {
        assertEquals(
            LiveChange(rules = false, apps = false),
            LiveChange.between(config().put("sessionTerms", JSONObject().put("endpointPort", 51830)), config())
        )
    }

    @Test
    fun `the circle of servers is no change to the engine`() {
        val circle = JSONArray("""[{"config":{"sessionServerId":"b.example"}}]""")
        assertEquals(LiveChange(rules = false, apps = false), LiveChange.between(config(), config().put("serverCircle", circle)))
    }

    @Test
    fun `anything else waits for a reconnect`() {
        assertEquals(LiveRefusal(LiveWait.OTHER), LiveChange.between(config(), config(rules = "[]", mtu = "1420", digest = "b")))
    }

    @Test
    fun `a value is told apart by its type and by whether it is there at all`() {
        val refusal = LiveRefusal(LiveWait.OTHER)

        assertEquals(refusal, LiveChange.between(config().put("keepalive", 25), config().put("keepalive", "25")))
        assertEquals(refusal, LiveChange.between(config(), config().put("killSwitch", JSONObject.NULL)))
        assertEquals(refusal, LiveChange.between(config().put("killSwitch", JSONObject.NULL), config()))
    }

    @Test
    fun `the same document in another key order is no change`() {
        val running = config()
        val reordered = JSONObject()
        running.keys().asSequence().toList().reversed().forEach { reordered.put(it, running.get(it)) }

        assertEquals(LiveChange(rules = false, apps = false), LiveChange.between(running, reordered))
    }

    @Test
    fun `a refusal names what it waits for`() {
        fun waiting(next: JSONObject, running: JSONObject = config()) =
            (LiveChange.between(running, next) as? LiveRefusal)?.waitsFor

        assertEquals(LiveWait.LOCAL_NETWORK, waiting(config().put("bypassLocalNetwork", true)))
        assertEquals(LiveWait.DNS, waiting(config().put("dnsTransport", "doh")))
        assertEquals(LiveWait.LOCAL_NETWORK, waiting(config().put("dnsTransport", "doh").put("bypassLocalNetwork", true)))
        assertEquals(LiveWait.OTHER, waiting(config().put("somethingNew", true)))
        assertEquals(LiveWait.OTHER, waiting(config(mtu = "1420")))
        assertEquals(LiveWait.DNS, waiting(config(), running = config().put("dnsTransport", "doh")))
        assertEquals(LiveWait.DNS, waiting(config().put("dnsTransport", 1), running = config().put("dnsTransport", "1")))
        assertEquals(LiveWait.OTHER, waiting(config().put("dnsTransport", JSONObject.NULL)))
        assertEquals(LiveWait.DNS, waiting(config().put("somethingNew", JSONObject.NULL).put("dnsTransport", "doh")))
    }

    @Test
    fun `the reasons are the ones the desktop service gives`() {
        val shared = JSONObject(checkNotNull(javaClass.getResource("/live_waits.json")).readText())
        val order = shared.getJSONArray("order")
        val keys = shared.getJSONObject("keys")

        assertEquals(LiveWait.ORDER, (0 until order.length()).map(order::getString))
        assertEquals(LiveWait.KEYS, keys.keys().asSequence().associateWith(keys::getString))
    }

    @Test
    fun `the country of the server is no change to the engine, alone and beside another server`() {
        val nothing = LiveChange(rules = false, apps = false)
        val here = config().put("sessionCountry", "nl")

        assertEquals(nothing, LiveChange.between(here, config().put("sessionCountry", "de")))
        assertEquals(nothing, LiveChange.between(here, config()))
        assertEquals(nothing, LiveChange.between(config(), here))
        assertEquals(
            nothing.copy(server = true),
            LiveChange.between(here, config(host = "b.example", digest = "b").put("sessionCountry", "de"))
        )
    }

    @Test
    fun `when the second link is used is no change to the engine, whether there is room for it is`() {
        fun used(mode: String) = config().put("dualPath", mode)

        assertEquals(LiveChange(rules = false, apps = false), LiveChange.between(used("handover"), used("always")))
        assertEquals(LiveRefusal(LiveWait.OTHER), LiveChange.between(used("off"), used("always")))
        assertEquals(LiveRefusal(LiveWait.OTHER), LiveChange.between(used("always"), used("off")))
    }
}
