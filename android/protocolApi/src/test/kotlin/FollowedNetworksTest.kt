package io.verqis.client.protocol

import org.json.JSONException
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class FollowedNetworksTest {

    private fun followed(config: String) = FollowedNetworks.of(JSONObject(config))

    private fun present(config: String) = checkNotNull(followed(config))

    private fun subnets(vararg texts: String) = texts.map(::subnet)

    private fun failureOf(config: String): Exception {
        try {
            followed(config)
        } catch (e: BadConfigException) {
            return e
        } catch (e: JSONException) {
            return e
        }
        fail("read")
        error("unreachable")
    }

    @Test
    fun `without the bypass nothing is followed and nothing else is read`() {
        assertNull(followed("""{"bypassLocalNetwork": false, "connectedLocalNetworks": ["nonsense"]}"""))
        assertNull(followed("""{"bypassLocalNetwork": "true", "connectedLocalNetworks": ["10.0.0.0/8"]}"""))
        assertNull(followed("""{"connectedLocalNetworks": ["10.0.0.0/8"]}"""))
    }

    @Test
    fun `static local networks alone follow nothing`() {
        assertNull(
            followed(
                """{"bypassLocalNetwork": true, "connectedLocalNetworks": [], "localNetworkRoutes": [],
                "localNetworks": ["10.0.0.0/8"]}"""
            )
        )
    }

    @Test
    fun `a gateway network partly sent into the tunnel is no candidate`() {
        val networks = present(
            """{"bypassLocalNetwork": true, "localNetworkRoutes": [{"network": "10.60.0.0/16", "gateway": "192.168.10.1"}],
            "localNetworks": ["10.60.0.0/17", "10.60.128.0/17"], "connectedLocalNetworks": []}"""
        )

        assertTrue(networks.candidates.isEmpty())
        assertEquals(subnets("10.60.0.0/16"), networks.gateways)
        for (under in listOf(subnets(), subnets("10.60.1.0/24"), subnets("192.168.1.0/24"))) {
            assertTrue(networks.keptOut(under).isEmpty())
            assertTrue(subnet("10.60.0.0/16") in networks.connected(under))
        }
    }

    @Test
    fun `a gateway network listed whole is a candidate, compared masked`() {
        val networks = present(
            """{"bypassLocalNetwork": true, "localNetworkRoutes": [{"network": "10.50.0.0/16"}],
            "localNetworks": ["10.50.0.1/16"]}"""
        )

        assertEquals(subnets("10.50.0.0/16"), networks.candidates)
    }

    @Test
    fun `gateway entries without a network are skipped`() {
        val networks = present(
            """{"bypassLocalNetwork": true, "localNetworkRoutes": ["x", {"gateway": "192.168.10.1"},
            {"network": "  "}, {"network": "10.50.0.0/16"}]}"""
        )

        assertEquals(subnets("10.50.0.0/16"), networks.gateways)
    }

    @Test
    fun `an unreadable followed network fails by its field`() {
        for ((config, field) in listOf(
            """{"bypassLocalNetwork": true, "localNetworkRoutes": [{"network": "10.50.0.0/99"}]}""" to "localNetworkRoutes",
            """{"bypassLocalNetwork": true, "connectedLocalNetworks": ["10.0.0.0/8", "bad"]}""" to "connectedLocalNetworks",
            """{"bypassLocalNetwork": true, "connectedLocalNetworks": [""]}""" to "connectedLocalNetworks",
        )) {
            val failure = failureOf(config)
            assertTrue(failure.toString(), failure is BadConfigException && field in failure.message.orEmpty())
            assertEquals(ErrorCode.INVALID_CONFIG, ErrorCode.of(failure))
        }
    }

    @Test
    fun `a followed network that is not a string is a JSON error`() {
        val failure = failureOf("""{"bypassLocalNetwork": true, "connectedLocalNetworks": [42]}""")

        assertTrue(failure is JSONException)
        assertEquals(ErrorCode.INVALID_CONFIG, ErrorCode.of(failure))
    }

    @Test
    fun `a candidate is narrowed to the networks under the tunnel`() {
        val under = subnets("10.20.0.0/16", "fd00::/64")
        val wide = present("""{"bypassLocalNetwork": true, "connectedLocalNetworks": ["10.0.0.0/8"]}""")

        assertEquals(under, wide.connected(under))
        assertEquals(setOf(subnet("10.20.0.0/16")), wide.keptOut(under))
        assertEquals(
            setOf(subnet("10.20.5.0/24")),
            present("""{"bypassLocalNetwork": true, "connectedLocalNetworks": ["10.20.5.0/24"]}""").keptOut(under)
        )
        assertTrue(
            present("""{"bypassLocalNetwork": true, "connectedLocalNetworks": ["172.16.0.0/12"]}""").keptOut(under).isEmpty()
        )
    }

    @Test
    fun `a gateway network on the network under the tunnel counts once`() {
        val networks = present(
            """{"bypassLocalNetwork": true, "localNetworkRoutes": [{"network": "192.168.1.0/24"}]}"""
        )

        assertEquals(subnets("192.168.1.0/24"), networks.connected(subnets("192.168.1.0/24")))
    }

    @Test
    fun `one parsed config answers differently on different networks`() {
        val networks = present(
            """{"bypassLocalNetwork": true, "connectedLocalNetworks": ["10.0.0.0/8", "192.168.0.0/16"],
            "localNetworkRoutes": [{"network": "10.50.0.0/16", "gateway": "192.168.10.1"}],
            "localNetworks": ["10.0.0.0/8", "10.50.0.0/16", "192.168.0.0/16"]}"""
        )

        assertEquals(setOf(subnet("10.50.0.0/16")), networks.keptOut(subnets()))
        assertEquals(subnets("10.50.0.0/16", "192.168.1.0/24").toSet(), networks.keptOut(subnets("192.168.1.0/24")))
        assertEquals(subnets("10.20.0.0/16", "10.50.0.0/16").toSet(), networks.keptOut(subnets("10.20.0.0/16")))
    }

    @Test
    fun `with nothing under the tunnel candidates are narrowed to the gateway networks`() {
        val networks = present(
            """{"bypassLocalNetwork": true, "connectedLocalNetworks": ["10.0.0.0/8", "10.50.1.0/24", "172.16.0.0/12"],
            "localNetworkRoutes": [{"network": "10.50.0.0/16", "gateway": "192.168.10.1"}]}"""
        )

        assertEquals(subnets("10.50.0.0/16", "10.50.1.0/24").toSet(), networks.keptOut(subnets()))
    }
}
