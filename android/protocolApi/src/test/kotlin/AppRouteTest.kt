package io.verqis.client.protocol

import io.verqis.client.util.NetworkTransport
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class AppRouteTest {

    private fun routed() = InterfaceSpec.Builder(blocking = true, mtu = 0).addAddress(subnet("10.8.0.2/32"))
        .includeRoute(subnet("0.0.0.0/0")).keepInTunnel(OWN_PACKAGE)

    private fun refusal(spec: InterfaceSpec, app: String, transport: NetworkTransport?, installedAt: Long? = null) =
        FlowOwnerGuard.verdict(listOf(app), null, spec.blocked, AppPauses(), transport) { installedAt }

    @Test
    fun `an app the interface leaves out goes past the tunnel whatever the address`() {
        val excluding = routed().excludeApp("com.example.game").build()
        val including = routed().includeApp("org.example.browser").build()

        assertEquals(AppRoute.Bypass(), AppRoute.of("com.example.game", excluding, null, null))
        assertEquals(AppRoute.Bypass(), AppRoute.of("com.example.game", including, null, null))
        assertEquals(AppRoute.Rules(null, null), AppRoute.of("org.example.browser", including, null, null))
        assertEquals(AppRoute.Rules(null, null), AppRoute.of(OWN_PACKAGE, including, null, null))
    }

    @Test
    fun `a blocked app is named with why, and one blocked on the other network follows the routes`() {
        val spec = routed().blockApp("com.example.game").blockApp("com.example.chat", BlockedOn.CELLULAR).build()

        assertEquals(
            AppRoute.Blocked(AppBlockReason.ALWAYS, null),
            AppRoute.of("com.example.game", spec, refusal(spec, "com.example.game", NetworkTransport.WIFI), null),
        )
        assertEquals(
            AppRoute.Blocked(AppBlockReason.NETWORK, BlockedOn.CELLULAR),
            AppRoute.of("com.example.chat", spec, refusal(spec, "com.example.chat", NetworkTransport.CELLULAR), null),
        )
        assertEquals(
            AppRoute.Rules(BlockedOn.CELLULAR, null),
            AppRoute.of("com.example.chat", spec, refusal(spec, "com.example.chat", NetworkTransport.WIFI), null),
        )
    }

    @Test
    fun `an app installed after the switch is named new, and one let through says until when`() {
        val spec = routed().blockApp("com.example.game").blockAppsInstalledAfter(1_000L).build()

        assertEquals(
            AppRoute.Blocked(AppBlockReason.NEW, null),
            AppRoute.of("org.example.fresh", spec, refusal(spec, "org.example.fresh", null, installedAt = 2_000L), null),
        )
        assertEquals(AppRoute.Rules(null, 5_000L), AppRoute.of("com.example.game", spec, null, 5_000L))
    }

    @Test
    fun `an app follows the list through another app of its uid, which is named`() {
        val sharing = listOf("com.example.game", "com.example.chat")
        val excluding = routed().excludeApp("com.example.chat").build()
        val including = routed().includeApp("com.example.chat").build()
        val blocking = routed().blockApp("com.example.chat").build()
        val refused = FlowOwnerGuard.verdict(sharing, null, blocking.blocked, AppPauses(), null)

        assertEquals(AppRoute.Bypass("com.example.chat"), AppRoute.of("com.example.game", excluding, null, null, sharing))
        assertEquals(
            AppRoute.Rules(null, null, "com.example.chat"),
            AppRoute.of("com.example.game", including, null, null, sharing),
        )
        assertEquals(
            AppRoute.Blocked(AppBlockReason.ALWAYS, null, "com.example.chat"),
            AppRoute.of("com.example.game", blocking, refused, null, sharing),
        )
        assertEquals(AppRoute.Bypass(), AppRoute.of("com.example.chat", excluding, null, null, sharing))
    }

    @Test
    fun `the wire form is the one the desktop service writes`() {
        assertEquals(
            """{"verdict":"blocked","reason":"network","network":"wifi"}""",
            AppRoute.Blocked(AppBlockReason.NETWORK, BlockedOn.WIFI).toJson().toString(),
        )
        assertEquals("""{"verdict":"bypass","owner":"com.example.chat"}""", AppRoute.Bypass("com.example.chat").toJson().toString())
        assertEquals("""{"verdict":"rules","pausedUntil":5000}""", AppRoute.Rules(null, 5_000L).toJson().toString())
    }
}
