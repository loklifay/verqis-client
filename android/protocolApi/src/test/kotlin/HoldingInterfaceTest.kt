package io.verqis.client.protocol

import io.verqis.client.util.Subnet
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

private const val OWN = "io.verqis.client"

@RunWith(RobolectricTestRunner::class)
class HoldingInterfaceTest {

    private fun config(type: Int, apps: String, blocked: String = "[]") = JSONObject(
        """
        {
          "protocol": "awg",
          "appSplitTunnelType": $type,
          "splitTunnelApps": $apps,
          "blockedApps": $blocked
        }
        """
    )

    @Test
    fun `the hold routes what a full tunnel does and answers names inside itself`() {
        val held = holdingConfigOf(null, OWN)

        assertEquals(
            setOf(Subnet.of("0.0.0.0", 0), Subnet.of("2000::", 3)),
            held.routes.filter { it.include }.map { it.subnet }.toSet()
        )
        assertTrue(held.resolvers.all { address -> held.addresses.any { it.address == address } })
        assertTrue(held.includedApps.isEmpty())
        assertTrue(held.excludedApps.isEmpty())
    }

    @Test
    fun `an application left out of the session is left out of the hold`() {
        val held = holdingConfigOf(config(type = 2, apps = """["org.example.bank", "$OWN"]"""), OWN)

        assertEquals(setOf("org.example.bank"), held.excludedApps)
    }

    @Test
    fun `only the chosen applications are held, the app's own and blocked ones with them`() {
        val held = holdingConfigOf(
            config(type = 1, apps = """["org.example.browser"]""", blocked = """["org.example.game"]"""),
            OWN
        )

        assertEquals(setOf("org.example.browser", "org.example.game", OWN), held.includedApps)
    }

    @Test
    fun `lists that do not parse hold every application`() {
        val held = holdingConfigOf(JSONObject("""{"appSplitTunnelType": 7, "splitTunnelApps": []}"""), OWN)

        assertTrue(held.includedApps.isEmpty())
        assertTrue(held.excludedApps.isEmpty())
    }
}
