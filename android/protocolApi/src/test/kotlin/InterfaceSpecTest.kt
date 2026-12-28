package io.verqis.client.protocol

import io.verqis.client.util.AddressRange
import io.verqis.client.util.RouteStep
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
class InterfaceSpecTest {

    private fun spec(mtu: Int = 0, blocking: Boolean = true) =
        InterfaceSpec.Builder(blocking, mtu).addAddress(subnet("10.8.0.2/32"))

    private fun InterfaceSpec.Builder.failure(): BadConfigException {
        try {
            build()
        } catch (e: BadConfigException) {
            return e
        }
        fail("built")
        error("unreachable")
    }

    @Test
    fun `an interface without an address is a bad config`() {
        InterfaceSpec.Builder(blocking = false, mtu = 0).includeRoute(subnet("0.0.0.0/0")).failure()
    }

    @Test
    fun `an interface without a route is a bad config`() {
        spec().failure()
    }

    @Test
    fun `both site lists at once are a bad config`() {
        spec().includeRoute(subnet("0.0.0.0/0"))
            .includeSite(subnet("10.0.0.0/8"))
            .excludeSite(subnet("192.168.0.0/16"))
            .failure()
    }

    @Test
    fun `a negative size is a bad config and zero chooses one`() {
        spec(mtu = -1).includeRoute(subnet("0.0.0.0/0")).failure()

        assertEquals(0, spec(mtu = 0).includeRoute(subnet("0.0.0.0/0")).build().mtu)
    }

    @Test
    fun `every problem is named in one failure`() {
        val failure = InterfaceSpec.Builder(blocking = true, mtu = -1).failure()

        val message = failure.message.orEmpty()
        assertTrue(message, "address" in message && "route" in message && "MTU" in message)
    }

    @Test
    fun `the default IPv6 route becomes global unicast`() {
        val routes = spec().includeRoute(subnet("::/0")).build().routes

        assertTrue(RouteStep(subnet("2000::/3"), include = true) in routes)
        assertTrue(routes.none { it.subnet == subnet("::/0") })
    }

    @Test
    fun `only these sites replace the default routes`() {
        val routes = spec().includeRoute(subnet("0.0.0.0/0")).includeRoute(subnet("::/0"))
            .includeSite(subnet("10.0.0.0/8"))
            .build().routes

        assertEquals(included("10.0.0.0/8").toSet(), routes.toSet())
    }

    @Test
    fun `only these sites keep the route the engine added to its server`() {
        val routes = spec().includeRoute(subnet("203.0.113.7/32")).includeSite(subnet("10.0.0.0/8")).build().routes

        assertEquals(included("10.0.0.0/8", "203.0.113.7/32").toSet(), routes.toSet())
    }

    @Test
    fun `all sites but these route the internet and exclude them`() {
        val routes = spec().excludeSite(subnet("192.168.0.0/16")).build().routes

        assertEquals((included("0.0.0.0/0", "2000::/3") + excluded("192.168.0.0/16")).toSet(), routes.toSet())
    }

    @Test
    @Config(sdk = [32])
    fun `below Android 13 exclusions become covering routes`() {
        val routes = spec().excludeSite(subnet("192.168.0.0/16")).build().routes

        assertTrue(routes.all { it.include })
        assertTrue(RouteStep(subnet("2000::/3"), include = true) in routes)
        assertTrue(routes.none { it.subnet == subnet("::1/128") })
        fun covered(address: String) =
            routes.any { AddressRange.of(it.subnet).contains(AddressRange.of(subnet(address))) }
        assertTrue(listOf("8.8.8.8", "10.0.0.1", "192.167.255.255", "192.169.0.0", "126.255.255.255").all(::covered))
        assertTrue(listOf("192.168.1.1", "127.0.0.1", "::1").none(::covered))
        assertTrue(covered("2001:db8::1"))
    }

    @Test
    fun `loopback routes are dropped`() {
        val routes = spec().includeRoute(subnet("0.0.0.0/0")).includeRoute(subnet("127.0.0.0/8"))
            .includeRoute(subnet("::1/128"))
            .build().routes

        assertEquals(included("0.0.0.0/0"), routes)
    }

    @Test
    fun `a loopback route of any length is dropped`() {
        val routes = spec().includeRoute(subnet("0.0.0.0/0")).includeRoute(subnet("127.5.0.0/16")).build().routes

        assertEquals(included("0.0.0.0/0"), routes)
    }

    @Test
    fun `an excluded default IPv6 route stays as it is`() {
        val routes = spec().includeRoute(subnet("0.0.0.0/0")).excludeRoute(subnet("::/0")).build().routes

        assertEquals(included("0.0.0.0/0") + excluded("::/0"), routes)
    }

    private fun routed() = spec().includeRoute(subnet("0.0.0.0/0")).keepInTunnel(OWN_PACKAGE)

    @Test
    fun `the own app joins a list of included apps`() {
        val built = routed().includeApp("org.example.browser").build()

        assertEquals(setOf("org.example.browser", OWN_PACKAGE), built.includedApps)
    }

    @Test
    fun `the own app leaves a list of excluded apps`() {
        val built = routed().excludeApp("org.example.bank").excludeApp(OWN_PACKAGE).build()

        assertEquals(setOf("org.example.bank"), built.excludedApps)
    }

    @Test
    fun `without lists the own app adds none`() {
        val built = routed().build()

        assertTrue(built.includedApps.isEmpty())
        assertTrue(built.excludedApps.isEmpty())
    }

    @Test
    fun `a blocked app is taken into the interface under either list`() {
        val including = routed().includeApp("org.example.browser").blockApp("com.example.game").build()
        val excluding = routed().excludeApp("org.example.bank").excludeApp("com.example.game")
            .blockApp("com.example.game")
            .build()

        assertEquals(setOf("org.example.browser", "com.example.game", OWN_PACKAGE), including.includedApps)
        assertEquals(setOf("org.example.bank"), excluding.excludedApps)
        assertEquals(setOf("com.example.game"), excluding.blockedApps)
    }

    @Test
    fun `the own app is never blocked`() {
        assertTrue(routed().blockApp(OWN_PACKAGE).build().blockedApps.isEmpty())
    }

    @Test
    fun `specs read alike build the same interface, and a size or an app tells them apart`() {
        val built = routed().build()

        assertTrue(built.buildsSameInterface(routed().build()))
        assertFalse(built.buildsSameInterface(spec(mtu = 1280).includeRoute(subnet("0.0.0.0/0")).keepInTunnel(OWN_PACKAGE).build()))
        assertFalse(built.buildsSameInterface(routed().blockApp("org.example.bank").build()))
    }
}
