package io.verqis.client.protocol

import android.net.ConnectivityManager
import android.system.OsConstants
import io.verqis.client.util.NetworkTransport
import java.net.InetAddress
import java.net.InetSocketAddress
import java.util.concurrent.CyclicBarrier
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
class FlowOwnerGuardTest {

    private val resolver = "10.8.1.1"
    private val resolvers = setOf(InetAddress.getByName(resolver))

    private fun built(
        strict: Boolean = true,
        included: Set<String> = emptySet(),
        excluded: Set<String> = emptySet(),
        blocked: Set<String> = emptySet(),
        newSince: Long? = null,
        exempt: Set<InetAddress> = emptySet(),
        refusals: OwnerRefusals = OwnerRefusals(),
        transport: NetworkTransport? = NetworkTransport.WIFI,
    ) = FlowOwnerGuard.forConfig(
        RuntimeEnvironment.getApplication(),
        strictEnabled = strict,
        spec = InterfaceSpec.Builder(blocking = true, mtu = 0).addAddress(subnet("10.8.1.2/32")).globalRoutes().apply {
            included.forEach(::includeApp)
            excluded.forEach(::excludeApp)
            blocked.forEach(::blockApp)
            newSince?.let(::blockAppsInstalledAfter)
        }.build(),
        exemptTargets = exempt,
        refusals = refusals,
        pauses = AppPauses(),
    ) { transport }

    private fun FlowOwnerGuard.allow(network: String, source: String, sourcePort: Long, target: String, port: Long) =
        admit(network, source, sourcePort, target, port, local = false) == FlowAdmission.ADMITTED

    private fun guard() = checkNotNull(
        built(included = setOf("org.example.chosen"), exempt = resolvers).guard
    )

    @Test
    fun `a guard built is a strict split in force, and one not asked for is off`() {
        assertEquals(StrictSplitState.ACTIVE, built(included = setOf("org.example.chosen")).strictSplit)
        assertEquals(StrictSplitState.OFF, built().strictSplit)
        assertNull(built().guard)
    }

    @Test
    fun `blocked apps build a guard of their own, without a strict split`() {
        val result = built(strict = false, excluded = setOf("org.example.excluded"), blocked = setOf("com.example.game"))

        assertEquals(StrictSplitState.OFF, result.strictSplit)
        assertEquals(AppBlockState.ACTIVE, result.appBlock)
        assertFalse(checkNotNull(result.guard).strict)
    }

    @Test
    @Config(sdk = [28])
    fun `below Android 10 a strict split asked for is unsupported`() {
        val result = built(excluded = setOf("org.example.excluded"))

        assertNull(result.guard)
        assertEquals(StrictSplitState.UNSUPPORTED, result.strictSplit)
        assertEquals(AppBlockState.OFF, result.appBlock)
    }

    @Test
    @Config(sdk = [28])
    fun `below Android 10 blocked apps are unsupported too`() {
        val result = built(strict = false, blocked = setOf("com.example.game"))

        assertNull(result.guard)
        assertEquals(AppBlockState.UNSUPPORTED, result.appBlock)
    }

    private fun verdict(
        owners: List<String>,
        split: SplitList?,
        blocked: BlockedApps,
        transport: NetworkTransport? = null,
        pauses: AppPauses = AppPauses(),
        installedAt: (String) -> Long? = { null },
    ) = FlowOwnerGuard.verdict(owners, split, blocked, pauses, transport, installedAt)

    @Test
    fun `a blocked owner is refused whatever the split says`() {
        val blocked = BlockedApps(setOf("com.example.game"))

        assertEquals(Refusal.Blocked("com.example.game"), verdict(listOf("com.example.game"), null, blocked))
        assertEquals(
            Refusal.Blocked("com.example.game"),
            verdict(listOf("com.example.game"), SplitList(true, setOf("com.example.game")), blocked),
        )
        assertNull(verdict(listOf("org.example.browser"), null, blocked))
    }

    @Test
    fun `an owner blocked on one kind of network is refused there alone`() {
        val blocked = BlockedApps(
            setOf("com.example.game", "com.example.video"),
            mapOf("com.example.game" to BlockedOn.CELLULAR, "com.example.video" to BlockedOn.WIFI),
        )
        val game = listOf("com.example.game")
        val video = listOf("com.example.video")

        assertEquals(Refusal.Blocked("com.example.game"), verdict(game, null, blocked, NetworkTransport.CELLULAR))
        assertNull(verdict(game, null, blocked, NetworkTransport.WIFI))
        assertNull(verdict(game, null, blocked, NetworkTransport.ETHERNET))
        assertEquals(Refusal.Blocked("com.example.video"), verdict(video, null, blocked, NetworkTransport.WIFI))
        assertEquals(Refusal.Blocked("com.example.video"), verdict(video, null, blocked, NetworkTransport.ETHERNET))
        assertNull(verdict(video, null, blocked, NetworkTransport.CELLULAR))
    }

    @Test
    fun `a network of neither kind, or none known, refuses an owner blocked on either`() {
        val blocked = BlockedApps(
            setOf("com.example.game", "com.example.video"),
            mapOf("com.example.game" to BlockedOn.CELLULAR, "com.example.video" to BlockedOn.WIFI),
        )

        for (transport in listOf(NetworkTransport.OTHER, null)) {
            assertEquals(Refusal.Blocked("com.example.game"), verdict(listOf("com.example.game"), null, blocked, transport))
            assertEquals(Refusal.Blocked("com.example.video"), verdict(listOf("com.example.video"), null, blocked, transport))
        }
    }

    @Test
    fun `a paused owner goes through until its pause is up, and on to the split`() {
        var now = 1_000L
        val pauses = AppPauses { now }
        pauses.take(JSONObject().put(AppPauses.CONFIG_KEY, JSONObject().put("com.example.game", 2_000L)))
        val blocked = BlockedApps(setOf("com.example.game", "com.example.video"))
        val including = SplitList(includeMode = true, apps = setOf("org.example.chosen"))

        assertNull(verdict(listOf("com.example.game"), null, blocked, pauses = pauses))
        assertEquals(Refusal.StrictSplit, verdict(listOf("com.example.game"), including, blocked, pauses = pauses))
        assertEquals(Refusal.Blocked("com.example.video"), verdict(listOf("com.example.video"), null, blocked, pauses = pauses))
        now = 2_000L
        assertEquals(Refusal.Blocked("com.example.game"), verdict(listOf("com.example.game"), null, blocked, pauses = pauses))
    }

    @Test
    fun `a pause the service gave lets an app through beside the config, the later of two counting`() {
        var granted = mapOf("com.example.game" to 3_000L)
        val pauses = AppPauses({ granted }) { 1_000L }
        pauses.take(JSONObject().put(AppPauses.CONFIG_KEY, JSONObject().put("com.example.game", 2_000L)))

        assertEquals(3_000L, pauses.pausedUntil("com.example.game"))
        pauses.take(JSONObject())
        assertTrue(pauses.letsThrough("com.example.game"))
        granted = mapOf("com.example.game" to 500L)
        assertFalse(pauses.letsThrough("com.example.game"))
    }

    @Test
    fun `a pause taken back with the next config blocks again at once`() {
        val pauses = AppPauses { 1_000L }
        pauses.take(JSONObject().put(AppPauses.CONFIG_KEY, JSONObject().put("com.example.game", 2_000L)))
        pauses.take(JSONObject())

        assertFalse(pauses.letsThrough("com.example.game"))
    }

    @Test
    fun `an owner blocked on the other network is judged by the split it was taken into`() {
        val blocked = BlockedApps(setOf("com.example.game"), mapOf("com.example.game" to BlockedOn.CELLULAR))
        val including = SplitList(includeMode = true, apps = setOf("org.example.chosen", "com.example.game"))

        assertNull(verdict(listOf("com.example.game"), including, blocked, NetworkTransport.WIFI))
    }

    @Test
    fun `under a strict split an owner is judged by its list`() {
        val including = SplitList(includeMode = true, apps = setOf("org.example.chosen"))
        val excluding = SplitList(includeMode = false, apps = setOf("org.example.excluded"))

        assertNull(verdict(listOf("org.example.chosen"), including, BlockedApps.NONE))
        assertEquals(Refusal.StrictSplit, verdict(listOf("org.example.other"), including, BlockedApps.NONE))
        assertEquals(Refusal.StrictSplit, verdict(listOf("org.example.excluded"), excluding, BlockedApps.NONE))
        assertNull(verdict(listOf("org.example.other"), excluding, BlockedApps.NONE))
    }

    @Test
    fun `an app installed after the moment is refused until it is listed, and one before or of the system is not`() {
        val blocked = BlockedApps(emptySet(), newSince = 1_000L)
        val installed = mapOf("com.example.fresh" to 1_001L, "com.example.old" to 1_000L)

        assertEquals(
            Refusal.Blocked("com.example.fresh"),
            verdict(listOf("com.example.fresh"), null, blocked, installedAt = installed::get),
        )
        assertNull(verdict(listOf("com.example.old"), null, blocked, installedAt = installed::get))
        assertNull(verdict(listOf("com.android.updated"), null, blocked, installedAt = installed::get))
        assertNull(verdict(listOf("com.example.fresh"), null, BlockedApps(emptySet()), installedAt = installed::get))
    }

    @Test
    fun `a new app paused passes, and one blocked by name keeps its network`() {
        val pauses = AppPauses { 1_000L }
        pauses.take(JSONObject().put(AppPauses.CONFIG_KEY, JSONObject().put("com.example.fresh", 2_000L)))
        val blocked = BlockedApps(
            setOf("com.example.game"),
            mapOf("com.example.game" to BlockedOn.CELLULAR),
            newSince = 1_000L,
        )
        val installed = { _: String -> 5_000L }

        assertNull(verdict(listOf("com.example.fresh"), null, blocked, pauses = pauses, installedAt = installed))
        assertNull(verdict(listOf("com.example.game"), null, blocked, NetworkTransport.WIFI, installedAt = installed))
    }

    @Test
    fun `blocking new apps alone builds a guard`() {
        val result = built(strict = false, newSince = 1_000L)

        assertEquals(AppBlockState.ACTIVE, result.appBlock)
        assertFalse(checkNotNull(result.guard).strict)
    }

    @Test
    fun `an owner a uid shares with a blocked app is refused`() {
        assertEquals(
            Refusal.Blocked("com.example.game"),
            verdict(listOf("org.example.shared", "com.example.game"), null, BlockedApps(setOf("com.example.game"))),
        )
    }

    @Test
    fun `a flow whose owner names nobody passes where only apps are blocked`() {
        val guard = checkNotNull(built(strict = false, blocked = setOf("com.example.game")).guard)

        assertTrue(guard.allow("tcp", "10.8.1.2", 40000, "198.51.100.7", 443))
    }

    @Test
    fun `a refusal is counted for the session, and an admitted flow is not`() {
        val refusals = OwnerRefusals()
        val strict = checkNotNull(built(included = setOf("org.example.chosen"), refusals = refusals).guard)
        val blocking = checkNotNull(built(strict = false, blocked = setOf("com.example.game"), refusals = refusals).guard)

        assertFalse(strict.allow("tcp", "10.8.1.2", 40000, "198.51.100.7", 443))
        assertTrue(blocking.allow("tcp", "10.8.1.2", 40001, "198.51.100.7", 443))
        refusals.note(Refusal.Blocked("com.example.game"))

        assertEquals(1L, refusals.strictSplitNow())
        assertEquals(mapOf("com.example.game" to 1L), refusals.blockedNow())
    }

    @Test
    fun `the first refusal of each blocked app is said once a session`() {
        val said = mutableListOf<String>()
        val refusals = OwnerRefusals { said += it }

        repeat(3) { refusals.note(Refusal.Blocked("com.example.game")) }
        refusals.note(Refusal.StrictSplit)
        refusals.note(Refusal.Blocked("com.example.video"))

        assertEquals(listOf("com.example.game", "com.example.video"), said)
        assertEquals(mapOf("com.example.game" to 3L, "com.example.video" to 1L), refusals.blockedNow())
    }

    @Test
    fun `refusals of one app on many threads are all counted and said once`() {
        val said = AtomicInteger()
        val refusals = OwnerRefusals { said.incrementAndGet() }
        val together = CyclicBarrier(8)

        (1..8).map {
            thread {
                together.await()
                repeat(1_000) { refusals.note(Refusal.Blocked("com.example.game")) }
            }
        }.forEach { it.join() }

        assertEquals(mapOf("com.example.game" to 8_000L), refusals.blockedNow())
        assertEquals(1, said.get())
    }

    @Test
    fun `a session where the system names no owner says so, and one named owner is enough`() {
        val blind = OwnerRefusals()
        repeat(20) { blind.noteLookup(ownerNamed = false) }
        val active = TunnelStatistics.EMPTY.copy(strictSplit = StrictSplitState.ACTIVE.wire)

        assertEquals(StrictSplitState.BLIND.wire, active.withRefusals(blind).strictSplit)

        val seen = OwnerRefusals()
        seen.noteLookup(ownerNamed = true)
        repeat(20) { seen.noteLookup(ownerNamed = false) }
        assertEquals(StrictSplitState.ACTIVE.wire, active.withRefusals(seen).strictSplit)
        assertEquals("", TunnelStatistics.EMPTY.withRefusals(blind).strictSplit)
    }

    /** Names [packages] as the owner of every flow: the system service here gives every flow one uid. */
    private fun ownedBy(vararg packages: String) {
        val app = RuntimeEnvironment.getApplication()
        val uid = checkNotNull(app.getSystemService(ConnectivityManager::class.java)).getConnectionOwnerUid(
            OsConstants.IPPROTO_UDP,
            InetSocketAddress(InetAddress.getByName("10.8.1.2"), 40000),
            InetSocketAddress(InetAddress.getByName(resolver), 53),
        )
        shadowOf(app.packageManager).setPackagesForUid(uid, *packages)
    }

    private fun questionsAllowed(guard: FlowOwnerGuard) = listOf(
        guard.allow("udp", "10.8.1.2", 40000, resolver, 53),
        guard.allow("tcp", "10.8.1.2", 40001, resolver, 53),
        guard.allow("tcp", "10.8.1.2", 40002, resolver, 853),
    )

    @Test
    fun `a question to the resolver from an owner the system cannot name passes under a strict split`() {
        val refusals = OwnerRefusals()
        val guard = checkNotNull(
            built(included = setOf("org.example.chosen"), exempt = resolvers, refusals = refusals).guard
        )

        assertEquals(listOf(true, true, true), questionsAllowed(guard))
        assertEquals(0L, refusals.strictSplitNow())
    }

    @Test
    fun `a question to the resolver from an owner the split refuses is refused`() {
        ownedBy("org.example.excluded")
        val refusals = OwnerRefusals()
        val guard = checkNotNull(
            built(excluded = setOf("org.example.excluded"), exempt = resolvers, refusals = refusals).guard
        )

        assertEquals(listOf(false, false, false), questionsAllowed(guard))
        assertEquals(3L, refusals.strictSplitNow())
    }

    @Test
    fun `a question to the resolver from a blocked owner is refused`() {
        ownedBy("com.example.game")
        val refusals = OwnerRefusals()
        val guard = checkNotNull(
            built(strict = false, blocked = setOf("com.example.game"), exempt = resolvers, refusals = refusals).guard
        )

        assertEquals(listOf(false, false, false), questionsAllowed(guard))
        assertEquals(mapOf("com.example.game" to 3L), refusals.blockedNow())
    }

    private fun toTheRouter(guard: FlowOwnerGuard, local: Boolean) =
        guard.admit("tcp", "10.8.1.2", 40000, "192.168.1.1", 443, local)

    @Test
    fun `a blocked owner reaches what the local network bypass takes, and that is no refusal`() {
        ownedBy("com.example.game")
        val refusals = OwnerRefusals()
        val guard = checkNotNull(built(strict = false, blocked = setOf("com.example.game"), refusals = refusals).guard)

        assertEquals(FlowAdmission.ADMITTED_LOCALLY, toTheRouter(guard, local = true))
        assertTrue(refusals.blockedNow().isEmpty())
        assertEquals(FlowAdmission.REFUSED, toTheRouter(guard, local = false))
        assertEquals(mapOf("com.example.game" to 1L), refusals.blockedNow())
    }

    @Test
    fun `the local network bypass lets through neither an owner the split refuses nor one it shares a uid with`() {
        val guard = checkNotNull(
            built(excluded = setOf("org.example.excluded"), blocked = setOf("com.example.game")).guard
        )

        ownedBy("org.example.excluded")
        assertEquals(FlowAdmission.REFUSED, toTheRouter(guard, local = true))
        ownedBy("org.example.excluded", "com.example.game")
        assertEquals(FlowAdmission.REFUSED, toTheRouter(guard, local = true))
        ownedBy("org.example.browser")
        assertEquals(FlowAdmission.ADMITTED, toTheRouter(guard, local = true))
    }

    @Test
    fun `a question to the resolver from an owner the split admits passes`() {
        ownedBy("org.example.chosen")

        assertEquals(listOf(true, true, true), questionsAllowed(guard()))
    }

    @Test
    fun `any other port on the resolver is an ordinary flow`() {
        val guard = guard()

        assertFalse(guard.allow("tcp", "10.8.1.2", 40000, resolver, 443))
        assertFalse(guard.allow("udp", "10.8.1.2", 40000, resolver, 853))
    }

    @Test
    fun `a refusal repeated for every flow is said once a minute with its count`() {
        var now = 0L
        val tally = FlowOwnerGuard.Tally(60_000L) { now }

        assertEquals(1, tally.note())
        now = 30_000L
        assertNull(tally.note())
        assertNull(tally.note())
        now = 60_000L
        assertEquals(3, tally.note())
        now = 61_000L
        assertNull(tally.note())
    }
}
