package io.verqis.client.util

import android.content.Context
import android.net.ConnectivityManager
import android.net.ConnectivityManager.NetworkCallback
import android.net.LinkProperties
import android.net.Network
import android.os.Handler
import android.os.Looper
import java.time.Duration
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowNetwork

@RunWith(RobolectricTestRunner::class)
class UnderlayWatcherTest {

    private class FakeRegistrar : UnderlayRegistrar {
        override var retriesTransientFailure = false
        var failures = mutableListOf<SecurityException>()
        var registrations = 0
        var unregistrations = 0
        val reported = mutableListOf<Network>()

        override fun register(callback: NetworkCallback, handler: Handler) {
            failures.removeFirstOrNull()?.let { throw it }
            registrations++
        }

        override fun unregister(callback: NetworkCallback) {
            unregistrations++
        }

        override fun reportUnreachable(network: Network) {
            reported += network
        }
    }

    private val changes = mutableListOf<Set<NetworkChange>>()
    private val health = mutableListOf<Boolean>()
    private var firstNetworks = 0
    private val listener = object : UnderlayListener {
        override fun onNetworkChange(changes: Set<NetworkChange>) {
            this@UnderlayWatcherTest.changes += changes
        }

        override fun onLinkHealth(carrying: Boolean) {
            health += carrying
        }

        override fun onFirstNetwork() {
            firstNetworks++
        }
    }
    private val registrar = FakeRegistrar()
    private val watcher = UnderlayWatcher(registrar, listener) { it.mtu }
    private val one: Network = ShadowNetwork.newInstance(1)
    private val two: Network = ShadowNetwork.newInstance(2)

    @Before
    fun setUp() {
        runBlocking { watcher.bind() }
    }

    private fun advance(seconds: Long) = shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(seconds))

    private fun waitMillis(millis: Long) = shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(millis))

    private val callback get() = watcher.networkCallback

    private fun arrives(network: Network, validated: Boolean = true, link: LinkProperties = linkProperties()) {
        callback.onAvailable(network)
        callback.onCapabilitiesChanged(network, capabilities(validated = validated))
        callback.onLinkPropertiesChanged(network, link)
        callback.onBlockedStatusChanged(network, false)
    }

    private val moved = listOf(setOf(NetworkChange.MOVED))
    private val none = emptyList<Set<NetworkChange>>()

    private fun dualStack(address: String, gateways: List<String> = emptyList()) =
        linkProperties(addresses = listOf("192.168.1.10/24", address), gateways = gateways)

    @Test
    fun `the first network is no change`() {
        arrives(one)

        assertEquals(none, changes)
    }

    @Test
    fun `a second network is a move`() {
        arrives(one)
        arrives(two)

        assertEquals(moved, changes)
    }

    @Test
    fun `a replacement after a loss is a move`() {
        arrives(one)
        callback.onLost(one)
        arrives(two)

        assertEquals(moved, changes)
    }

    @Test
    fun `an unvalidated network waits for validation`() {
        arrives(one)
        arrives(two, validated = false)
        assertEquals(none, changes)

        callback.onCapabilitiesChanged(two, capabilities())

        assertEquals(moved, changes)
    }

    @Test
    fun `validation repeated reports nothing new`() {
        arrives(one)
        arrives(two)
        callback.onCapabilitiesChanged(two, capabilities())

        assertEquals(moved, changes)
    }

    @Test
    fun `an unvalidated network settles after five seconds`() {
        arrives(one)
        callback.onLost(one)
        arrives(two, validated = false)

        advance(5)

        assertEquals(moved, changes)
    }

    @Test
    fun `a network lost before its timer reports nothing`() {
        arrives(one)
        arrives(two, validated = false)
        callback.onLost(two)

        advance(5)

        assertEquals(none, changes)
    }

    @Test
    fun `validation before the timer is one change not two`() {
        arrives(one)
        arrives(two, validated = false)
        callback.onCapabilitiesChanged(two, capabilities())

        advance(5)

        assertEquals(moved, changes)
    }

    @Test
    fun `an unvalidated replacement lifts the pause of the loss`() {
        arrives(one)
        callback.onLost(one)
        arrives(two, validated = false)

        advance(5)
        callback.onCapabilitiesChanged(two, capabilities(validated = false))

        assertEquals(listOf(true, false, true), health)
    }

    @Test
    fun `losing validation stops carrying`() {
        arrives(one)
        callback.onCapabilitiesChanged(one, capabilities(validated = false))

        advance(5)

        assertEquals(listOf(true, false), health)
    }

    @Test
    fun `capabilities without a link do not settle a network`() {
        arrives(one)
        callback.onAvailable(two)
        callback.onCapabilitiesChanged(two, capabilities())
        assertEquals(none, changes)

        callback.onLinkPropertiesChanged(two, linkProperties(mtu = 1280))
        callback.onBlockedStatusChanged(two, false)

        assertEquals(moved, changes)
        assertEquals(1280, watcher.snapshot().linkMtu)
    }

    @Test
    fun `a new resolver is judged after the window`() {
        arrives(one)
        callback.onLinkPropertiesChanged(one, linkProperties(resolvers = listOf("192.168.1.53")))
        assertEquals(none, changes)

        advance(1)

        assertEquals(listOf(setOf(NetworkChange.RESOLVERS)), changes)
        assertEquals(listOf(parseAddress("192.168.1.53")), watcher.snapshot().resolvers)
    }

    @Test
    fun `a new mtu is a size change`() {
        arrives(one)
        callback.onLinkPropertiesChanged(one, linkProperties(mtu = 1400))

        advance(1)

        assertEquals(listOf(setOf(NetworkChange.MTU)), changes)
    }

    @Test
    fun `changes of one window are told together`() {
        arrives(one)
        callback.onLinkPropertiesChanged(one, linkProperties(mtu = 1400, resolvers = listOf("192.168.1.53")))

        advance(1)

        assertEquals(listOf(setOf(NetworkChange.MTU, NetworkChange.RESOLVERS)), changes)
    }

    @Test
    fun `a move stands for every other change`() {
        arrives(one)
        callback.onLinkPropertiesChanged(one, linkProperties(addresses = listOf("10.0.0.7/24"), mtu = 1400))

        advance(1)

        assertEquals(moved, changes)
    }

    @Test
    fun `the same properties report nothing`() {
        arrives(one)
        callback.onLinkPropertiesChanged(one, linkProperties())

        advance(1)

        assertEquals(none, changes)
    }

    @Test
    fun `a burst is judged once by its last event`() {
        arrives(one)
        callback.onLinkPropertiesChanged(one, linkProperties(resolvers = listOf("192.168.1.53")))
        callback.onLinkPropertiesChanged(one, linkProperties(mtu = 1400))
        callback.onLinkPropertiesChanged(one, linkProperties(mtu = 1400, resolvers = listOf("192.168.1.54")))

        advance(1)

        assertEquals(listOf(setOf(NetworkChange.MTU, NetworkChange.RESOLVERS)), changes)
    }

    @Test
    fun `a window restarts with each event`() {
        arrives(one)
        callback.onLinkPropertiesChanged(one, linkProperties(mtu = 1400))
        waitMillis(700)
        callback.onLinkPropertiesChanged(one, linkProperties(mtu = 1300))
        waitMillis(700)
        assertEquals(none, changes)

        waitMillis(300)

        assertEquals(listOf(setOf(NetworkChange.MTU)), changes)
    }

    @Test
    fun `repeats of the same properties do not hold a change back`() {
        arrives(one)
        callback.onLinkPropertiesChanged(one, linkProperties(mtu = 1400))
        repeat(4) {
            waitMillis(200)
            callback.onLinkPropertiesChanged(one, linkProperties(mtu = 1400))
        }

        waitMillis(200)

        assertEquals(listOf(setOf(NetworkChange.MTU)), changes)
    }

    @Test
    fun `a run of different properties is judged by its last one within a bound`() {
        arrives(one)
        for (mtu in listOf(1400, 1300, 1400, 1300, 1400, 1300)) {
            callback.onLinkPropertiesChanged(one, linkProperties(mtu = mtu))
            waitMillis(500)
        }

        assertEquals(listOf(setOf(NetworkChange.MTU)), changes)
        assertEquals(1300, watcher.snapshot().linkMtu)
    }

    @Test
    fun `a change undone within the window says nothing`() {
        arrives(one)
        callback.onLinkPropertiesChanged(one, linkProperties(mtu = 1400))
        waitMillis(300)
        callback.onLinkPropertiesChanged(one, linkProperties())

        advance(4)

        assertEquals(none, changes)
    }

    @Test
    fun `a new default gateway moves the session`() {
        arrives(one, link = dualStack("2001:db8:1:2::a/64", listOf("fe80::1", "192.168.1.1")))
        callback.onLinkPropertiesChanged(one, dualStack("2001:db8:1:2::a/64", listOf("fe80::1", "192.168.1.254")))

        advance(1)

        assertEquals(moved, changes)
    }

    @Test
    fun `gateway order does not matter`() {
        arrives(one, link = dualStack("2001:db8:1:2::a/64", listOf("fe80::1", "192.168.1.1")))
        callback.onLinkPropertiesChanged(one, dualStack("2001:db8:1:2::a/64", listOf("192.168.1.1", "fe80::1")))

        advance(1)

        assertEquals(none, changes)
    }

    @Test
    fun `another first address of the same set is a new fingerprint`() {
        arrives(one, link = linkProperties(addresses = listOf("192.168.1.10/24", "10.0.0.10/24")))
        callback.onLinkPropertiesChanged(one, linkProperties(addresses = listOf("10.0.0.10/24", "192.168.1.10/24")))

        advance(1)

        assertEquals(listOf(setOf(NetworkChange.SUBNETS)), changes)
    }

    @Test
    fun `another first gateway of one family is a new fingerprint`() {
        arrives(one, link = linkProperties(gateways = listOf("192.168.1.1", "192.168.1.254")))
        callback.onLinkPropertiesChanged(one, linkProperties(gateways = listOf("192.168.1.254", "192.168.1.1")))

        advance(1)

        assertEquals(listOf(setOf(NetworkChange.SUBNETS)), changes)
    }

    @Test
    fun `a temporary address inside the same 64 does not move the session`() {
        arrives(one, link = dualStack("2001:db8:1:2::a/64"))
        callback.onLinkPropertiesChanged(one, dualStack("2001:db8:1:2::b/64"))

        advance(1)

        assertEquals(none, changes)
    }

    @Test
    fun `a new 64 moves the session`() {
        arrives(one, link = dualStack("2001:db8:1:2::a/64"))
        callback.onLinkPropertiesChanged(one, dualStack("2001:db8:1:3::a/64"))

        advance(1)

        assertEquals(moved, changes)
    }

    @Test
    fun `a new mask over the same address is a change of subnets`() {
        arrives(one, link = linkProperties(addresses = listOf("192.168.8.10/24")))
        callback.onLinkPropertiesChanged(one, linkProperties(addresses = listOf("192.168.8.10/25")))
        advance(1)
        callback.onLinkPropertiesChanged(one, linkProperties(addresses = listOf("192.168.8.10/25", "2001:db8:1:2::a/64")))
        advance(1)
        callback.onLinkPropertiesChanged(one, linkProperties(addresses = listOf("192.168.8.10/25", "2001:db8:1:2::a/56")))
        advance(1)

        val subnets = setOf(NetworkChange.SUBNETS)
        assertEquals(listOf(subnets, setOf(NetworkChange.MOVED), subnets), changes)
    }

    @Test
    fun `a link-local address does not count as a place`() {
        arrives(one, link = dualStack("fe80::1/64"))
        callback.onLinkPropertiesChanged(one, dualStack("fe80::2/64"))

        advance(1)

        assertEquals(none, changes)
    }

    @Test
    fun `a change is judged against what was last reported`() {
        arrives(one)
        callback.onLinkPropertiesChanged(one, linkProperties(mtu = 1400))
        advance(1)

        callback.onLinkPropertiesChanged(one, linkProperties(mtu = 1400))
        advance(1)

        assertEquals(listOf(setOf(NetworkChange.MTU)), changes)
    }

    @Test
    fun `a window of a lost network reports nothing`() {
        arrives(one)
        callback.onLinkPropertiesChanged(one, linkProperties(resolvers = listOf("192.168.1.53")))
        callback.onLost(one)

        advance(1)

        assertEquals(none, changes)
    }

    @Test
    fun `a replacement is a move and the first stays one first`() {
        arrives(one)
        arrives(two)

        assertEquals(1, firstNetworks)
        assertEquals(moved, changes)
    }

    @Test
    fun `an unvalidated first network counts once it settles`() {
        arrives(one, validated = false)
        assertEquals(0, firstNetworks)

        advance(5)

        assertEquals(1, firstNetworks)
    }

    @Test
    fun `the snapshot keeps addresses with their prefixes unmasked`() {
        arrives(one, link = linkProperties(addresses = listOf("192.168.1.10/24", "fd00::5/64")))

        assertEquals(
            listOf("192.168.1.10/24", "fd00::5/64"),
            watcher.snapshot().addresses.map { it.toString() }
        )
    }

    @Test
    fun `the change of a validated capabilities event comes before its health`() {
        val order = mutableListOf<String>()
        val ordered = UnderlayWatcher(registrar, object : UnderlayListener {
            override fun onNetworkChange(changes: Set<NetworkChange>) {
                order += "change"
            }

            override fun onLinkHealth(carrying: Boolean) {
                order += "health"
            }

            override fun onFirstNetwork() {
                order += "first"
            }
        }) { it.mtu }

        ordered.networkCallback.onLinkPropertiesChanged(one, linkProperties())
        ordered.networkCallback.onCapabilitiesChanged(one, capabilities())
        ordered.networkCallback.onBlockedStatusChanged(one, false)

        assertEquals(listOf("first", "health"), order)
    }

    @Test
    fun `a timer that fires before the link waits for the link and reports once`() {
        arrives(one)
        callback.onCapabilitiesChanged(two, capabilities(validated = false))

        advance(5)
        assertEquals(none, changes)

        callback.onLinkPropertiesChanged(two, linkProperties())
        callback.onBlockedStatusChanged(two, false)
        assertEquals(moved, changes)

        advance(1)
        assertEquals(moved, changes)
    }

    @Test
    fun `an unbind forgets everything without a word`() {
        arrives(one)
        health.clear()

        watcher.unbind()
        advance(5)

        assertEquals(0, health.size)
        assertFalse(watcher.snapshot().hasNetwork)
        assertEquals(1, registrar.unregistrations)
    }

    @Test
    fun `after an unbind and a bind the first network is first again`() {
        arrives(one)
        watcher.unbind()
        runBlocking { watcher.bind() }
        firstNetworks = 0
        changes.clear()
        health.clear()

        arrives(one)

        assertEquals(1, firstNetworks)
        assertEquals(none, changes)
        assertEquals(listOf(true), health)
    }

    @Test
    fun `an unbind without a bind does nothing`() {
        val idle = UnderlayWatcher(FakeRegistrar(), listener) { it.mtu }

        idle.unbind()

        assertFalse(idle.snapshot().hasNetwork)
    }

    @Test
    fun `a second bind registers nothing`() {
        runBlocking { watcher.bind() }

        assertEquals(1, registrar.registrations)
    }

    @Test
    fun `onLosing of the current network stops carrying and of another does nothing`() {
        arrives(one)
        health.clear()

        callback.onLosing(two, 1000)
        assertEquals(0, health.size)

        callback.onLosing(one, 1000)
        assertEquals(listOf(false), health)
    }

    @Test
    fun `onAvailable changes nothing`() {
        arrives(one)
        health.clear()

        callback.onAvailable(one)

        assertEquals(0, health.size)
    }

    @Test
    fun `a network closed to the app stops carrying and carries again once open`() {
        arrives(one)
        health.clear()

        callback.onBlockedStatusChanged(one, true)
        callback.onCapabilitiesChanged(one, capabilities(validated = true))
        callback.onBlockedStatusChanged(one, false)

        assertEquals(listOf(false, true), health)
        assertEquals(none, changes)
    }

    @Test
    fun `a network that lost its validation after the wait carries again only once validated`() {
        arrives(one, validated = false)
        advance(5)
        callback.onCapabilitiesChanged(one, capabilities())
        callback.onCapabilitiesChanged(one, capabilities(validated = false))
        health.clear()

        callback.onBlockedStatusChanged(one, true)
        callback.onBlockedStatusChanged(one, false)
        assertEquals(emptyList<Boolean>(), health)

        callback.onCapabilitiesChanged(one, capabilities())
        assertEquals(listOf(true), health)
    }

    @Test
    fun `a block of another network does nothing`() {
        arrives(one)
        health.clear()

        callback.onBlockedStatusChanged(two, true)

        assertEquals(0, health.size)
    }

    @Test
    fun `an unvalidated network closed to the app carries only once open`() {
        callback.onCapabilitiesChanged(one, capabilities(validated = false))
        callback.onLinkPropertiesChanged(one, linkProperties())
        callback.onBlockedStatusChanged(one, true)
        advance(5)
        assertEquals(emptyList<Boolean>(), health)

        callback.onBlockedStatusChanged(one, false)

        assertEquals(listOf(true), health)
        assertEquals(1, firstNetworks)
    }

    @Test
    fun `a loss keeps the first-network memory`() {
        arrives(one)
        callback.onLost(one)
        firstNetworks = 0

        arrives(two)

        assertEquals(0, firstNetworks)
    }

    @Test
    fun `a lost network leaves an empty snapshot`() {
        arrives(one)

        callback.onLost(one)

        val snapshot = watcher.snapshot()
        assertNull(snapshot.network)
        assertFalse(snapshot.hasNetwork)
        assertEquals(0, snapshot.linkMtu)
        assertTrue(snapshot.resolvers.isEmpty())
        assertTrue(snapshot.addresses.isEmpty())
    }

    @Test
    fun `waiting for a network gives up at its limit`() {
        var answer: Boolean? = null
        CoroutineScope(Dispatchers.Main.immediate).launch { answer = watcher.awaitNetwork(2_000) }

        waitMillis(1_999)
        assertNull(answer)
        waitMillis(2)

        assertEquals(false, answer)
    }

    @Test
    fun `a link in time answers at once without settling`() {
        var answer: Boolean? = null
        CoroutineScope(Dispatchers.Main.immediate).launch { answer = watcher.awaitNetwork(2_000) }
        waitMillis(300)

        callback.onLinkPropertiesChanged(one, linkProperties())
        waitMillis(1)

        assertEquals(true, answer)
        assertEquals(0, firstNetworks)
    }

    @Test
    fun `waiting for an open network outlasts a block and needs no validation`() {
        var opened = false
        CoroutineScope(Dispatchers.Main.immediate).launch {
            watcher.awaitOpenNetwork()
            opened = true
        }
        callback.onCapabilitiesChanged(one, capabilities(validated = false))
        callback.onBlockedStatusChanged(one, true)
        callback.onLinkPropertiesChanged(one, linkProperties())
        waitMillis(1)
        assertFalse(opened)

        callback.onBlockedStatusChanged(one, false)
        waitMillis(1)

        assertTrue(opened)
    }

    @Test
    fun `waiting for an open network does not take a link whose access is not yet reported`() {
        var opened = false
        CoroutineScope(Dispatchers.Main.immediate).launch {
            watcher.awaitOpenNetwork()
            opened = true
        }
        callback.onCapabilitiesChanged(one, capabilities(validated = false))
        callback.onLinkPropertiesChanged(one, linkProperties())
        waitMillis(1)
        assertFalse(opened)

        callback.onBlockedStatusChanged(one, true)
        waitMillis(1)
        assertFalse(opened)

        callback.onBlockedStatusChanged(one, false)
        waitMillis(1)

        assertTrue(opened)
    }

    @Test
    fun `a recheck reports the current network and nothing without one`() {
        watcher.requestRecheck()
        assertTrue(registrar.reported.isEmpty())

        arrives(one)
        watcher.requestRecheck()

        assertEquals(listOf(one), registrar.reported)
    }

    @Test
    fun `android 11 retries its transient security failure once a second`() {
        val flaky = FakeRegistrar().apply {
            retriesTransientFailure = true
            failures = MutableList(3) { SecurityException("Package android does not belong to 10123") }
        }
        val bound = UnderlayWatcher(flaky, listener) { it.mtu }
        var finished = false
        CoroutineScope(Dispatchers.Main.immediate).launch {
            bound.bind()
            finished = true
        }

        waitMillis(2_500)
        assertFalse(finished)
        waitMillis(600)

        assertTrue(finished)
        assertEquals(1, flaky.registrations)
    }

    @Test
    fun `any other security failure is thrown at once`() {
        val strict = FakeRegistrar().apply {
            retriesTransientFailure = true
            failures = mutableListOf(SecurityException("Denied"))
        }
        val bound = UnderlayWatcher(strict, listener) { it.mtu }

        assertThrows(SecurityException::class.java) { runBlocking { bound.bind() } }
    }

    @Test
    fun `the transient failure gives up after three hundred attempts`() {
        val failing = FakeRegistrar().apply {
            retriesTransientFailure = true
            failures = MutableList(300) { SecurityException("Package android does not belong to 10123") }
        }
        val bound = UnderlayWatcher(failing, listener) { it.mtu }
        var thrown: Throwable? = null
        CoroutineScope(Dispatchers.Main.immediate).launch {
            try {
                bound.bind()
            } catch (e: SecurityException) {
                thrown = e
            }
        }

        advance(300)

        assertTrue(thrown is SecurityException)
        assertEquals(0, failing.registrations)
    }

    @Test
    fun `the system registration runs on the real manager`() {
        val app = RuntimeEnvironment.getApplication()
        val manager = app.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val real = UnderlayWatcher(app, listener)

        runBlocking { real.bind() }
        assertEquals(1, shadowOf(manager).networkCallbacks.size)

        real.unbind()
        assertTrue(shadowOf(manager).networkCallbacks.isEmpty())
    }

    @Test
    fun `the explicit test seam settles a network without timers`() {
        val app = RuntimeEnvironment.getApplication()
        val real = UnderlayWatcher(app, listener)

        real.deliver(one, capabilities(), linkProperties(mtu = 1380))

        assertEquals(1380, real.snapshot().linkMtu)
        assertEquals(1, firstNetworks)
    }

    @Test
    fun `a move is told once the access to the new network is, and before its health`() {
        arrives(one)
        health.clear()

        callback.onCapabilitiesChanged(two, capabilities())
        callback.onLinkPropertiesChanged(two, linkProperties())
        assertEquals(none, changes)
        callback.onBlockedStatusChanged(two, true)

        assertEquals(moved, changes)
        assertTrue(watcher.snapshot().blocked)
        assertEquals(listOf(false), health)
    }
}
