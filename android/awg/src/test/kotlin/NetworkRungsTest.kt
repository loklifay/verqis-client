package io.verqis.client.awg

import io.verqis.client.util.NetworkFingerprint
import io.verqis.client.util.NetworkTransport
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class NetworkRungsTest {

    private val home = NetworkFingerprint(NetworkTransport.WIFI, "192.168.1.0/24", "192.168.1.1")
    private val mobile = NetworkFingerprint(NetworkTransport.CELLULAR, null, null)

    private fun rungs() = NetworkRungs.of(
        JSONObject(
            """
            {"dpiNetworkRungs": [
              {"transport": "wifi", "subnet": "192.168.1.0/24", "gateway": "192.168.1.1",
               "names": [{"name": "blocked.example", "rung": -1}]},
              {"transport": "cellular", "names": [{"name": "blocked.example", "rung": 2}]}
            ]}
            """.trimIndent()
        )
    )

    private fun namesOf(document: String?): Map<String, Int> {
        val names = JSONArray(document ?: return emptyMap())
        return (0 until names.length()).associate {
            names.getJSONObject(it).let { learned -> learned.getString("name") to learned.getInt("rung") }
        }
    }

    @Test
    fun `each network the client saw gives its own rungs`() {
        val rungs = rungs()

        assertEquals(mapOf("blocked.example" to -1), namesOf(rungs.moveTo(home, "blocked.example\t0")))
        assertEquals(mapOf("blocked.example" to 2), namesOf(rungs.moveTo(mobile, "blocked.example\t-1")))
    }

    @Test
    fun `the same network again or an unknown one changes nothing`() {
        val rungs = rungs()
        rungs.moveTo(home, "")

        assertNull(rungs.moveTo(home, "blocked.example\t1"))
        assertNull(rungs.moveTo(null, "blocked.example\t1"))
        assertNull(rungs.moveTo(NetworkFingerprint(NetworkTransport.WIFI, "10.0.0.0/24", null), ""))
    }

    /** Only what moved while there was learned there, a rung carried in from elsewhere was not. */
    @Test
    fun `a climb on a network is kept for coming back to it`() {
        val rungs = rungs()
        rungs.moveTo(home, "blocked.example\t0\ncarried.example\t1")
        rungs.moveTo(mobile, "blocked.example\t1\ncarried.example\t1")

        assertEquals(mapOf("blocked.example" to 1), namesOf(rungs.moveTo(home, "blocked.example\t2")))
    }

    @Test
    fun `a new session starts on no network`() {
        val rungs = rungs()
        rungs.moveTo(home, "")
        rungs.restart()

        assertEquals(mapOf("blocked.example" to -1), namesOf(rungs.moveTo(home, "")))
    }

    /** A name taken off the list is not written again by coming back to a network it was learned on. */
    @Test
    fun `a forgotten name is not seeded again`() {
        val rungs = rungs()
        rungs.forget("blocked.example")

        assertNull(rungs.moveTo(home, ""))
        assertNull(rungs.moveTo(mobile, ""))
    }

    /** The paths of one name climb apart, and each goes back with the set it reached and how. */
    @Test
    fun `each path of a name is kept apart`() {
        val rungs = rungs()
        rungs.moveTo(home, "")
        val learned = "split.example\t0\t\t\t\t4t\tsilence\nsplit.example\t2\t\tmark\t\t6t\trace"
        rungs.moveTo(mobile, learned)

        val names = JSONArray(rungs.moveTo(home, learned))
        val split = (0 until names.length())
            .map { names.getJSONObject(it) }
            .filter { it.getString("name") == "split.example" }
            .map { "${it.getString("path")}:${it.getInt("rung")}:${it.optString("strategy")}:${it.getString("source")}" }
        assertEquals(listOf("4t:0::silence", "6t:2:mark:race"), split)
    }
}
