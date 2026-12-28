package io.verqis.client.protocol

import io.verqis.client.util.parseAddress
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** What the holding interface, which keeps the network shut between sessions, builds with no engine. */
@RunWith(RobolectricTestRunner::class)
class HoldingSpecTest {

    private fun base() = InterfaceSpec.Builder(blocking = true, mtu = 0)
        .addAddress(subnet("10.111.222.1/32"))
        .addAddress(subnet("fd00:111:222::1/128"))
        .addResolver(parseAddress("10.111.222.1"))
        .globalRoutes()

    private fun holding(config: String?): InterfaceSpec {
        if (config == null) return base().build()
        return try {
            base().appsFrom(JSONObject(config), OWN_PACKAGE).build()
        } catch (e: BadConfigException) {
            base().build()
        }
    }

    @Test
    fun `without a config the whole internet is held`() {
        val spec = holding(null)

        assertEquals(included("0.0.0.0/0", "2000::/3"), spec.routes.filter { it.include })
        assertTrue(spec.resolvers.all { resolver -> spec.addresses.any { it.address == resolver } })
        assertTrue(spec.includedApps.isEmpty())
        assertTrue(spec.excludedApps.isEmpty())
    }

    @Test
    fun `the own app leaves the excluded apps`() {
        val spec = holding("""{"appSplitTunnelType": 2, "splitTunnelApps": ["org.example.bank", "$OWN_PACKAGE"], "blockedApps": []}""")

        assertEquals(setOf("org.example.bank"), spec.excludedApps)
    }

    @Test
    fun `blocked apps and the own app join the included ones`() {
        val spec = holding("""{"appSplitTunnelType": 1, "splitTunnelApps": ["org.example.browser"], "blockedApps": ["org.example.game"]}""")

        assertEquals(setOf("org.example.browser", "org.example.game", OWN_PACKAGE), spec.includedApps)
    }

    @Test
    fun `a bad app list holds without lists`() {
        val spec = holding("""{"appSplitTunnelType": 7, "splitTunnelApps": []}""")

        assertTrue(spec.includedApps.isEmpty())
        assertTrue(spec.excludedApps.isEmpty())
    }

    @Test
    fun `the holding lists reach the builder as apps`() {
        val builder = RecordingBuilder()

        applyApps(builder, holding("""{"appSplitTunnelType": 2, "splitTunnelApps": ["org.example.bank"]}"""))

        assertEquals(listOf("org.example.bank"), builder.disallowed)
        assertTrue(builder.allowed.isEmpty())
    }
}
