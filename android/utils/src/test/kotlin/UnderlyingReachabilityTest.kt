package io.verqis.client.util

import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkCapabilities.NET_CAPABILITY_CAPTIVE_PORTAL
import android.net.NetworkCapabilities.NET_CAPABILITY_INTERNET
import android.net.NetworkCapabilities.NET_CAPABILITY_VALIDATED
import androidx.core.content.getSystemService
import io.verqis.client.util.Reachability
import android.os.Looper
import java.time.Duration
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowNetwork
import org.robolectric.shadows.ShadowNetworkCapabilities

@RunWith(RobolectricTestRunner::class)
class UnderlyingReachabilityTest {

    private val told = mutableListOf<Reachability>()
    private lateinit var reachability: UnderlyingReachability
    private lateinit var connectivityManager: ConnectivityManager

    @Before
    fun setUp() {
        val application = RuntimeEnvironment.getApplication()
        connectivityManager = checkNotNull(application.getSystemService<ConnectivityManager>())
        reachability = UnderlyingReachability(application) { told += it }
        reachability.bind()
    }

    private val callback: ConnectivityManager.NetworkCallback
        get() = shadowOf(connectivityManager).networkCallbacks.single()

    private fun network(id: Int): Network = ShadowNetwork.newInstance(id)

    private fun capabilities(validated: Boolean, portal: Boolean = false): NetworkCapabilities {
        val capabilities = ShadowNetworkCapabilities.newInstance()
        shadowOf(capabilities).addCapability(NET_CAPABILITY_INTERNET)
        if (validated) shadowOf(capabilities).addCapability(NET_CAPABILITY_VALIDATED)
        if (portal) shadowOf(capabilities).addCapability(NET_CAPABILITY_CAPTIVE_PORTAL)
        return capabilities
    }

    /** A new network as Android 10 and later bring it: what it is, then whether this app may use it. */
    private fun appears(network: Network, capabilities: NetworkCapabilities, blocked: Boolean = false) {
        callback.onCapabilitiesChanged(network, capabilities)
        callback.onBlockedStatusChanged(network, blocked)
    }

    @Test
    fun `nothing is answered before the system names a network`() {
        assertEquals(Reachability.UNKNOWN, reachability.answer)
        assertEquals(emptyList<Reachability>(), told)
    }

    /** A router whose uplink died keeps the Wi-Fi up and loses the validation. */
    @Test
    fun `a network that stops being validated is told once`() {
        appears(network(1), capabilities(validated = true))
        callback.onCapabilitiesChanged(network(1), capabilities(validated = false))
        callback.onCapabilitiesChanged(network(1), capabilities(validated = false))

        assertEquals(listOf(Reachability.VALIDATED, Reachability.UNVALIDATED), told)
    }

    @Test
    fun `one validated network is enough`() {
        appears(network(1), capabilities(validated = false))
        appears(network(2), capabilities(validated = true))

        assertEquals(Reachability.VALIDATED, reachability.answer)
    }

    @Test
    fun `a network held at a portal is named as one`() {
        appears(network(1), capabilities(validated = false, portal = true))

        assertEquals(Reachability.PORTAL, reachability.answer)
    }

    @Test
    fun `a portal beside a validated network is no reason to sign in`() {
        appears(network(1), capabilities(validated = false, portal = true))
        appears(network(2), capabilities(validated = true))

        assertEquals(Reachability.VALIDATED, reachability.answer)
    }

    /** Mobile data the system validated but holds closed to this app, as background restrictions do. */
    @Test
    fun `a validated network closed to the app does not end a portal`() {
        appears(network(1), capabilities(validated = false, portal = true))
        callback.onCapabilitiesChanged(network(2), capabilities(validated = true))

        assertEquals("validation waits for the word on access", Reachability.PORTAL, reachability.answer)

        callback.onBlockedStatusChanged(network(2), true)

        assertEquals(Reachability.PORTAL, reachability.answer)

        callback.onBlockedStatusChanged(network(2), false)

        assertEquals(Reachability.VALIDATED, reachability.answer)

        callback.onBlockedStatusChanged(network(2), true)

        assertEquals(Reachability.PORTAL, reachability.answer)

        callback.onBlockedStatusChanged(network(2), false)
        callback.onLost(network(2))

        assertEquals(
            listOf(Reachability.PORTAL, Reachability.VALIDATED, Reachability.PORTAL, Reachability.VALIDATED, Reachability.PORTAL),
            told
        )
    }

    @Test
    fun `the last network lost leaves nothing to answer through`() {
        appears(network(1), capabilities(validated = true))

        callback.onLost(network(1))

        assertEquals(Reachability.UNVALIDATED, reachability.answer)
    }

    @Test
    fun `letting go forgets the answer`() {
        appears(network(1), capabilities(validated = true))

        reachability.unbind()

        assertEquals(Reachability.UNKNOWN, reachability.answer)
        assertEquals(emptyList<ConnectivityManager.NetworkCallback>(), shadowOf(connectivityManager).networkCallbacks.toList())
    }
}

@RunWith(RobolectricTestRunner::class)
@Config(shadows = [RefusingConnectivityManager::class])
class UnderlyingReachabilityRetryTest {

    private val application = RuntimeEnvironment.getApplication()
    private val connectivityManager = checkNotNull(application.getSystemService<ConnectivityManager>())
    private val told = mutableListOf<Reachability>()
    private val reachability = UnderlyingReachability(application) { told += it }

    private val listening
        get() = shadowOf(connectivityManager).networkCallbacks

    @Before
    fun refuseNothing() {
        RefusingConnectivityManager.listenRefusals = 0
        RefusingConnectivityManager.listens = 0
    }

    private fun waitFor(duration: Duration) = shadowOf(Looper.getMainLooper()).idleFor(duration)

    @Test
    fun `a refused watch is asked again and then hears a portal and its end`() {
        RefusingConnectivityManager.listenRefusals = 1
        val network = ShadowNetwork.newInstance(1)

        reachability.bind()
        assertEquals(0, listening.size)
        waitFor(Duration.ofSeconds(1))

        val callback = listening.single()
        callback.onCapabilitiesChanged(network, capabilities(validated = false, captivePortal = true))
        callback.onBlockedStatusChanged(network, false)
        callback.onCapabilitiesChanged(network, capabilities(validated = true))

        assertEquals(listOf(Reachability.PORTAL, Reachability.VALIDATED), told)
    }

    @Test
    fun `a watch let go between attempts is not asked again`() {
        RefusingConnectivityManager.listenRefusals = 1

        reachability.bind()
        reachability.unbind()
        waitFor(Duration.ofMinutes(5))

        assertEquals(1, RefusingConnectivityManager.listens)
        assertEquals(0, listening.size)
    }
}
