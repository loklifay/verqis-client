package io.verqis.client.util

import io.verqis.client.util.NetworkFingerprint
import io.verqis.client.util.NetworkTransport
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

class NetworkServersTest {

    private val home = NetworkFingerprint(NetworkTransport.WIFI, "192.168.1.0/24", "192.168.1.1")
    private val cafe = NetworkFingerprint(NetworkTransport.WIFI, "10.20.30.0/24", "10.20.30.1")
    private val mobile = NetworkFingerprint(NetworkTransport.CELLULAR, null, null)

    private fun on(server: String) = NetworkStanding(NetworkWay(server))

    private fun servers() = NetworkServers(
        listOf(
            NetworkServerChoice(NetworkTransport.CELLULAR, null, NetworkWay("mobile"), "{mobile}"),
            NetworkServerChoice(NetworkTransport.WIFI, null, NetworkWay("wifi"), "{wifi}"),
            NetworkServerChoice(NetworkTransport.WIFI, home, NetworkWay("home"), "{home}")
        ),
        base = NetworkWay("base"),
        baseConfig = "{base}"
    )

    @Test
    fun `a network with no choice goes back to the session the app raised`() {
        val ethernet = NetworkFingerprint(NetworkTransport.ETHERNET, "10.0.0.0/24", "10.0.0.1")

        assertEquals("{base}", servers().configFor(ethernet, on("mobile")))
    }

    @Test
    fun `a session already on the server is left alone`() {
        assertNull(servers().configFor(mobile, on("mobile")))
    }

    @Test
    fun `an unknown network keeps whatever runs`() {
        assertNull(servers().configFor(null, on("base")))
    }

    @Test
    fun `a hand holds the choice until the device is somewhere else`() {
        val servers = servers()
        servers.heldByHand(cafe)

        assertNull(servers.configFor(cafe, on("base")))
        assertEquals("{mobile}", servers.configFor(mobile, on("base")))
        assertEquals("{wifi}", servers.configFor(cafe, on("mobile")))
    }
}

/** The cases the service's own choice is held to as well. */
@RunWith(RobolectricTestRunner::class)
class NetworkServerCasesTest {

    private fun parsed() = JSONObject(
        checkNotNull(javaClass.classLoader?.getResource("network_server_cases.json")) {
            "the cases are not on the test classpath"
        }.readText()
    )

    @Test
    fun `the move agrees with the service`() {
        val parsed = parsed()
        val networks = parsed.getJSONObject("networks")
        fun network(name: String) = checkNotNull(fingerprintOfEntry(networks.getJSONObject(name))) { name }
        fun way(entry: JSONObject) = NetworkWay(entry.getString("server"), entry.getString("container"))
        fun config(way: NetworkWay) = "${way.serverId}/${way.container}"
        val moves = parsed.getJSONArray("moves")
        assertTrue("no moves in the file", moves.length() > 0)

        for (index in 0 until moves.length()) {
            val case = moves.getJSONObject(index)
            val at = network(case.getString("at"))
            val entries = case.getJSONArray("choices")
            val choices = (0 until entries.length()).map { place ->
                val entry = entries.getJSONObject(place)
                NetworkServerChoice(
                    NetworkTransport.valueOf(entry.getString("transport").uppercase()),
                    entry.optString("network").ifEmpty { null }?.let(::network),
                    way(entry),
                    config(way(entry)),
                    named = entry.optBoolean("named")
                )
            }
            val base = way(case.getJSONObject("base"))
            val standing = case.getJSONObject("standing")
            val passed = standing.optJSONArray("passed")?.let { list ->
                PassedWays(at, (0 until list.length()).map(list::getString))
            }

            val raised = NetworkServers(choices, base, config(base))
                .configFor(at, NetworkStanding(way(standing), standing.optBoolean("moved"), passed))

            assertEquals(case.getString("name"), if (case.isNull("raised")) null else case.getString("raised"), raised)
        }
    }

    @Test
    fun `what did not answer on one network is tried on another`() {
        val mobile = NetworkFingerprint(NetworkTransport.CELLULAR, null, null)
        val home = NetworkFingerprint(NetworkTransport.WIFI, "192.168.1.0/24", "192.168.1.1")
        val servers = NetworkServers(
            listOf(NetworkServerChoice(NetworkTransport.CELLULAR, null, NetworkWay("a", "xray"), "{xray}", named = true)),
            NetworkWay("a", "awg"),
            "{awg}"
        )
        val config = JSONObject().put(PassedWays.CONFIG_KEY, PassedWays(home, listOf("xray")).toJson())

        val passed = PassedWays.of(config)

        assertEquals(PassedWays(home, listOf("xray")), passed)
        assertEquals("{xray}", servers.configFor(mobile, NetworkStanding(NetworkWay("a", "awg"), passed = passed)))
    }

    @Test
    fun `the choice agrees with the service`() {
        val parsed = parsed()
        val networks = parsed.getJSONObject("networks")
        fun network(name: String) = checkNotNull(fingerprintOfEntry(networks.getJSONObject(name))) { name }
        val cases = parsed.getJSONArray("cases")
        assertTrue("no cases in the file", cases.length() > 0)

        for (index in 0 until cases.length()) {
            val case = cases.getJSONObject(index)
            val entries = case.getJSONArray("choices")
            val choices = (0 until entries.length()).map { at ->
                val entry = entries.getJSONObject(at)
                val server = entry.getString("server")
                NetworkServerChoice(
                    NetworkTransport.valueOf(entry.getString("transport").uppercase()),
                    entry.optString("network").ifEmpty { null }?.let(::network),
                    NetworkWay(server),
                    "{$server}"
                )
            }
            val chosen = if (case.isNull("chosen")) "base" else case.getString("chosen")

            val config = NetworkServers(choices, base = NetworkWay("base"), baseConfig = "{base}")
                .configFor(network(case.getString("at")), NetworkStanding(NetworkWay("")))

            assertEquals(case.getString("name"), "{$chosen}", config)
        }
    }
}
