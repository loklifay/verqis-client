package io.verqis.client.util

import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Looper
import androidx.core.content.getSystemService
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
@Config(shadows = [RefusingConnectivityManager::class])
class UpLinksTest {

    private val application = RuntimeEnvironment.getApplication()
    private val connectivityManager = checkNotNull(application.getSystemService<ConnectivityManager>())
    private var changes = 0
    private val links = UpLinks(application) { changes++ }

    private val listening
        get() = shadowOf(connectivityManager).networkCallbacks

    @Before
    fun refuseNothing() {
        RefusingConnectivityManager.listenRefusals = 0
        RefusingConnectivityManager.listens = 0
    }

    private fun waitFor(duration: Duration) = shadowOf(Looper.getMainLooper()).idleFor(duration)

    private fun ethernet(): NetworkCapabilities = ShadowNetworkCapabilities.newInstance().also {
        shadowOf(it).addTransportType(NetworkCapabilities.TRANSPORT_ETHERNET)
        shadowOf(it).addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
    }

    @Test
    fun `a refused listen is asked again and then hears a link come up`() {
        RefusingConnectivityManager.listenRefusals = 1

        links.listen()
        links.listen()
        assertEquals(0, listening.size)
        assertEquals(NetworkTransport.CELLULAR, alternativeTransport(NetworkTransport.WIFI, links.transports))

        waitFor(Duration.ofSeconds(1))
        listening.single().onCapabilitiesChanged(ShadowNetwork.newInstance(4), ethernet())

        assertEquals(2, RefusingConnectivityManager.listens)
        assertEquals(1, changes)
        assertEquals(NetworkTransport.ETHERNET, alternativeTransport(NetworkTransport.WIFI, links.transports))
    }

    @Test
    fun `a listen stopped between attempts is not asked again`() {
        RefusingConnectivityManager.listenRefusals = 1

        links.listen()
        links.stop()
        waitFor(Duration.ofMinutes(5))

        assertEquals(1, RefusingConnectivityManager.listens)
        assertEquals(0, listening.size)
    }
}
