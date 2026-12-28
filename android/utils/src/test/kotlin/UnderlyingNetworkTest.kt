package io.verqis.client.util

import android.net.ConnectivityManager
import android.os.Looper
import androidx.core.content.getSystemService
import java.time.Duration
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowNetwork

@RunWith(RobolectricTestRunner::class)
@Config(shadows = [RefusingConnectivityManager::class])
class UnderlyingNetworkTest {

    private val application = RuntimeEnvironment.getApplication()
    private val connectivityManager = checkNotNull(application.getSystemService<ConnectivityManager>())
    private val underlying = UnderlyingNetwork(application)

    private val watching
        get() = shadowOf(connectivityManager).networkCallbacks.size

    @Before
    fun refuseNothing() {
        RefusingConnectivityManager.listenRefusals = 0
        RefusingConnectivityManager.listens = 0
    }

    private fun waitFor(duration: Duration) = shadowOf(Looper.getMainLooper()).idleFor(duration)

    @Test
    fun `a refused watch is asked again by itself`() {
        RefusingConnectivityManager.listenRefusals = 1

        underlying.bind()
        assertEquals(0, watching)
        waitFor(Duration.ofSeconds(1))

        assertEquals(1, watching)
        assertEquals(2, RefusingConnectivityManager.listens)
    }

    @Test
    fun `a second consumer of a refused watch does not take it for live`() {
        RefusingConnectivityManager.listenRefusals = 1
        underlying.bind()
        underlying.bind()

        underlying.unbind()
        underlying.unbind()
        waitFor(Duration.ofMinutes(5))

        assertEquals(0, watching)
        assertEquals(1, RefusingConnectivityManager.listens)
    }

    @Test
    fun `the last consumer ends a watch that was taken on a retry`() {
        RefusingConnectivityManager.listenRefusals = 1
        underlying.bind()
        waitFor(Duration.ofSeconds(1))

        underlying.unbind()

        assertEquals(0, watching)
    }

    @Test
    fun `a network closed to this app is passed over, and named attached again once it opens`() {
        underlying.bind()
        val callback = shadowOf(connectivityManager).networkCallbacks.single()
        val wifi = ShadowNetwork.newInstance(101)
        val other = ShadowNetwork.newInstance(102)
        callback.onCapabilitiesChanged(wifi, capabilities(wifi = true))
        callback.onBlockedStatusChanged(wifi, false)
        callback.onCapabilitiesChanged(other, capabilities())
        callback.onBlockedStatusChanged(other, false)
        assertEquals(wifi, underlying.network)

        callback.onBlockedStatusChanged(wifi, true)

        assertEquals(other, underlying.network)
        assertNull(underlying.attached(wifi.networkHandle))

        callback.onBlockedStatusChanged(wifi, false)

        assertEquals(wifi, underlying.network)
        assertEquals(wifi, underlying.attached(wifi.networkHandle))
    }

    @Test
    fun `the cost is the one of the network under the tunnel, and follows it`() {
        underlying.bind()
        val callback = shadowOf(connectivityManager).networkCallbacks.single()
        val wifi = ShadowNetwork.newInstance(101)
        shadowOf(connectivityManager).setLinkProperties(wifi, linkProperties())
        val tunnel = checkNotNull(connectivityManager.activeNetwork)
        shadowOf(connectivityManager).setNetworkCapabilities(tunnel, capabilities(vpn = true, metered = false))
        assertNull(underlying.seen())

        callback.onCapabilitiesChanged(wifi, capabilities(wifi = true, metered = true))
        assertEquals(true, underlying.seen()?.metered)

        callback.onCapabilitiesChanged(wifi, capabilities(wifi = true, metered = false))
        assertEquals(false, underlying.seen()?.metered)
    }
}
