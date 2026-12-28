package io.verqis.client.util

import io.verqis.client.util.NetworkTransport
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class DualPathPolicyTest {

    private val hold = 20_000L

    private fun policy(mode: DualPathMode) = DualPathPolicy(hold).apply { setMode(mode) }

    private fun budgeted(budget: Long) = DualPathPolicy(hold, budget).apply { setMode(DualPathMode.ALWAYS) }

    @Test
    fun `a session with the feature off never wants a second link`() {
        val policy = policy(DualPathMode.OFF)

        policy.failing()

        assertFalse(policy.wants(0L))
        assertEquals(0L, policy.decidesAgainAt(0L))
    }

    @Test
    fun `a session set to always wants one before anything happens`() {
        assertTrue(policy(DualPathMode.ALWAYS).wants(0L))
    }

    @Test
    fun `a failing link is what raises the second one`() {
        val policy = policy(DualPathMode.HANDOVER)

        assertFalse(policy.wants(0L))
        policy.failing()

        assertTrue(policy.wants(0L))
    }

    @Test
    fun `the second link stays for the hold after the first recovers`() {
        val policy = policy(DualPathMode.HANDOVER)

        policy.failing()
        policy.healthy(1_000L)

        assertTrue(policy.wants(1_000L))
        assertTrue(policy.wants(1_000L + hold - 1))
        assertFalse(policy.wants(1_000L + hold))
    }

    @Test
    fun `the end of the hold is a moment the caller is told about`() {
        val policy = policy(DualPathMode.HANDOVER)

        policy.failing()
        assertEquals(0L, policy.decidesAgainAt(1_000L))

        policy.healthy(1_000L)
        assertEquals(1_000L + hold, policy.decidesAgainAt(1_000L))
        assertEquals(0L, policy.decidesAgainAt(1_000L + hold))
    }

    @Test
    fun `faltering again inside the hold keeps the second link`() {
        val policy = policy(DualPathMode.HANDOVER)

        policy.failing()
        policy.healthy(1_000L)
        policy.failing()

        assertTrue(policy.wants(1_000L + hold))
        assertTrue(policy.wants(1_000L + hold * 10))
    }

    /** A healthy report arrives whenever a network validates, which on a still device is often. */
    @Test
    fun `a link that never faltered starts no hold`() {
        val policy = policy(DualPathMode.HANDOVER)

        policy.healthy(1_000L)

        assertFalse(policy.wants(1_000L))
        assertEquals(0L, policy.decidesAgainAt(1_000L))
    }

    @Test
    fun `the mode can be changed under a session`() {
        val policy = policy(DualPathMode.HANDOVER)

        policy.setMode(DualPathMode.ALWAYS)
        assertTrue(policy.wants(0L))

        policy.setMode(DualPathMode.OFF)
        assertFalse(policy.wants(0L))
    }

    @Test
    fun `a session that hears nothing back raises the second link`() {
        val policy = policy(DualPathMode.HANDOVER)

        policy.stalled(1_000L)

        assertTrue(policy.wants(1_000L))
        assertTrue(policy.wants(1_000L + hold - 1))
        assertFalse(policy.wants(1_000L + hold))
    }

    @Test
    fun `a stall that never ends buys only one hold`() {
        val policy = policy(DualPathMode.HANDOVER)

        policy.stalled(1_000L)
        policy.stalled(1_000L + hold)
        policy.stalled(1_000L + hold * 5)

        assertFalse(policy.wants(1_000L + hold))
        assertFalse(policy.wants(1_000L + hold * 5))
    }

    @Test
    fun `something arriving arms the next stall`() {
        val policy = policy(DualPathMode.HANDOVER)

        policy.stalled(1_000L)
        policy.carrying()
        policy.stalled(1_000L + hold * 2)

        assertTrue(policy.wants(1_000L + hold * 2))
    }

    @Test
    fun `the later of the two holds is the one waited for`() {
        val policy = policy(DualPathMode.HANDOVER)

        policy.failing()
        policy.healthy(1_000L)
        policy.stalled(5_000L)

        assertEquals(5_000L + hold, policy.decidesAgainAt(5_000L))
    }

    @Test
    fun `a spent budget leaves always to the failures of the first link`() {
        val policy = budgeted(1L)

        policy.countSecondLink(1L)

        assertFalse(policy.wants(0L))
        policy.failing()
        assertTrue(policy.wants(0L))
        policy.healthy(1_000L)
        assertEquals(1_000L + hold, policy.decidesAgainAt(1_000L))
    }

    @Test
    fun `a new session gives the budget back`() {
        val policy = budgeted(1L)
        policy.countSecondLink(1L)

        policy.newSession()

        assertTrue(policy.wants(0L))
    }

    @Test
    fun `the budget is spent by what the engine charged as metered`() {
        val policy = budgeted(100L)

        assertFalse(policy.countSecondLink(99L))
        assertTrue(policy.wants(0L))
        assertTrue(policy.countSecondLink(100L))
        assertTrue(policy.budgetSpent)
        assertFalse(policy.countSecondLink(400L))
    }

    @Test
    fun `a spent budget keeps always on a second link that costs nothing`() {
        val policy = budgeted(100L)
        policy.countSecondLink(100L)

        assertFalse(policy.wants(0L))
        assertTrue(policy.wants(0L, secondFree = true))
        assertEquals(0L, policy.decidesAgainAt(0L, secondFree = true))
        assertTrue(policy.budgetSpent)
    }

    @Test
    fun `what was spent stays spent under an engine raised again`() {
        val policy = budgeted(100L)
        policy.countSecondLink(60L)

        assertFalse(policy.countSecondLink(39L))
        assertTrue(policy.countSecondLink(40L))
    }

    @Test
    fun `the ceiling is where the engine's own count meets the budget`() {
        val policy = budgeted(100L)
        policy.countSecondLink(60L)
        policy.countSecondLink(10L)

        assertEquals(10L + 100L - 70L, policy.meteredCeiling())
    }

    @Test
    fun `only always has a ceiling, and only until the budget is spent`() {
        val policy = budgeted(100L)
        assertEquals(100L, policy.meteredCeiling())

        policy.setMode(DualPathMode.HANDOVER)
        assertEquals(NO_METERED_CEILING, policy.meteredCeiling())

        policy.setMode(DualPathMode.ALWAYS)
        policy.countSecondLink(100L)
        assertEquals(NO_METERED_CEILING, policy.meteredCeiling())
    }

    @Test
    fun `the engine stopping at the ceiling spends the budget once`() {
        val policy = budgeted(100L)

        assertTrue(policy.spentByEngine())

        assertTrue(policy.budgetSpent)
        assertFalse(policy.spentByEngine())
        assertFalse(policy.countSecondLink(400L))
    }

    @Test
    fun `a new session counts the budget from nothing`() {
        val policy = budgeted(100L)
        policy.countSecondLink(99L)

        policy.newSession()

        assertFalse(policy.countSecondLink(99L))
    }

    @Test
    fun `a session with the feature off is not raised by a stall either`() {
        val policy = policy(DualPathMode.OFF)

        policy.stalled(1_000L)

        assertFalse(policy.wants(1_000L))
    }
}

class LinkSizesTest {

    private val stored = mutableMapOf<String, Int>()
    private val times = mutableMapOf<String, Long>()
    private var clock = 1_000_000L
    private val sizes = LinkSizes(
        { stored[it] ?: 0 },
        { key, mtu -> stored[key] = mtu },
        { times[it] ?: 0L },
        { key, at -> times[key] = at },
        now = { clock }
    )

    @Test
    fun `each kind of link keeps its own size`() {
        sizes.remember(NetworkTransport.CELLULAR, 1300)
        sizes.remember(NetworkTransport.WIFI, 1500)

        assertEquals(1300, sizes.of(NetworkTransport.CELLULAR))
        assertEquals(1500, sizes.of(NetworkTransport.WIFI))
    }

    @Test
    fun `a kind never measured has no size`() {
        assertEquals(0, sizes.of(NetworkTransport.CELLULAR))
    }

    @Test
    fun `the newest measurement replaces the one before it`() {
        sizes.remember(NetworkTransport.CELLULAR, 1300)
        sizes.remember(NetworkTransport.CELLULAR, 1420)

        assertEquals(1420, sizes.of(NetworkTransport.CELLULAR))
    }

    @Test
    fun `a size older than a day is asked again`() {
        sizes.remember(NetworkTransport.CELLULAR, 1500)

        clock += LINK_SIZE_TRUST - 1
        assertEquals(1500, sizes.of(NetworkTransport.CELLULAR))

        clock += 1
        assertEquals(0, sizes.of(NetworkTransport.CELLULAR))
    }

    @Test
    fun `a size kept before sizes carried their time is asked again`() {
        stored["dualPath.linkMtu.CELLULAR"] = 1500

        assertEquals(0, sizes.of(NetworkTransport.CELLULAR))
    }

    @Test
    fun `nothing measured is not remembered as nothing`() {
        sizes.remember(NetworkTransport.CELLULAR, 1300)
        sizes.remember(NetworkTransport.CELLULAR, 0)

        assertEquals(1300, sizes.of(NetworkTransport.CELLULAR))
    }
}

class DualPathModeTest {

    @Test
    fun `the word that travels is the word that comes back`() {
        for (mode in DualPathMode.entries) {
            assertEquals(mode, DualPathMode.of(mode.wire))
        }
    }

    @Test
    fun `anything else is off`() {
        assertEquals(DualPathMode.OFF, DualPathMode.of(null))
        assertEquals(DualPathMode.OFF, DualPathMode.of(""))
        assertEquals(DualPathMode.OFF, DualPathMode.of("bonded"))
    }
}

class AlternativeTransportTest {

    @Test
    fun `with nothing else up the second link is the other kind`() {
        assertEquals(NetworkTransport.CELLULAR, alternativeTransport(NetworkTransport.WIFI, emptySet()))
        assertEquals(NetworkTransport.WIFI, alternativeTransport(NetworkTransport.CELLULAR, emptySet()))
        assertEquals(NetworkTransport.CELLULAR, alternativeTransport(NetworkTransport.ETHERNET, emptySet()))
        assertEquals(NetworkTransport.CELLULAR, alternativeTransport(null, emptySet()))
    }

    @Test
    fun `a link of another kind already up comes first`() {
        val wifi = NetworkTransport.WIFI
        val ethernet = NetworkTransport.ETHERNET
        val cellular = NetworkTransport.CELLULAR

        assertEquals(wifi, alternativeTransport(ethernet, setOf(ethernet, wifi)))
        assertEquals(ethernet, alternativeTransport(wifi, setOf(wifi, ethernet, cellular)))
        assertEquals(ethernet, alternativeTransport(cellular, setOf(cellular, ethernet)))
        assertEquals(wifi, alternativeTransport(ethernet, setOf(ethernet, cellular, wifi)))
        assertEquals(cellular, alternativeTransport(wifi, setOf(wifi, cellular)))
    }

    @Test
    fun `the primary link up alone changes nothing`() {
        assertEquals(
            NetworkTransport.CELLULAR,
            alternativeTransport(NetworkTransport.ETHERNET, setOf(NetworkTransport.ETHERNET))
        )
    }
}

class HoldClockTest {

    private var now = 1_000L
    private val clock = HoldClock { now }

    @Test
    fun `a link held twice counts both spells and not the gap`() {
        clock.held()
        now += 5_000
        clock.released()
        now += 60_000
        clock.held()
        now += 2_000

        assertEquals(7_000L, clock.millis())
    }

    @Test
    fun `asking again for a link already held does not restart its spell`() {
        clock.held()
        now += 3_000
        clock.held()
        now += 1_000
        clock.released()
        clock.released()

        assertEquals(4_000L, clock.millis())
    }

    @Test
    fun `a new session counts from nothing`() {
        clock.held()
        now += 3_000
        clock.reset()
        now += 1_000

        assertEquals(0L, clock.millis())
    }
}
