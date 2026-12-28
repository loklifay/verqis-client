package io.verqis.client

import android.app.AppOpsManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.VpnService
import android.os.Process
import io.verqis.client.protocol.TunnelState
import io.verqis.client.service.TunnelExtras
import io.verqis.client.service.TunnelFamily
import io.verqis.client.service.TunnelStateDocument
import io.verqis.client.service.TunnelStateFile
import io.verqis.client.service.waitUntil
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements

private val prepares = AtomicInteger()

/** On a consented app each of these calls takes the VPN from another app. */
@Implements(VpnService::class)
internal class CountingVpnService {
    companion object {
        @Implementation
        @JvmStatic
        fun prepare(@Suppress("UNUSED_PARAMETER") context: Context): Intent? {
            prepares.incrementAndGet()
            return null
        }
    }
}

@RunWith(RobolectricTestRunner::class)
@Config(shadows = [CountingVpnService::class])
internal class BootReturnReceiverTest {

    private val app = RuntimeEnvironment.getApplication()

    private val wanted = TunnelStateDocument(
        state = TunnelState.DISCONNECTED,
        serverName = "Home",
        family = TunnelFamily.AWG,
        alwaysOn = false,
        upWanted = true
    )

    @Before
    fun consented() {
        prepares.set(0)
        shadowOf(app.getSystemService(AppOpsManager::class.java))
            .setMode("android:activate_vpn", Process.myUid(), app.packageName, AppOpsManager.MODE_ALLOWED)
    }

    private fun updated(autoConnect: Boolean, state: TunnelStateDocument) {
        runBlocking {
            AutoConnectStore.store(AutoConnect(autoConnect))
            TunnelStateFile.write(state)
        }
        val ends = AtomicInteger()
        app.sendOrderedBroadcast(Intent(Intent.ACTION_MY_PACKAGE_REPLACED).setPackage(app.packageName), null, object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                ends.incrementAndGet()
            }
        }, null, 0, null, null)
        waitUntil("the broadcast finished") { ends.get() > 0 }
    }

    @Test
    fun `a tunnel left down takes the VPN from nobody`() {
        listOf(
            false to wanted,
            true to wanted.copy(upWanted = false),
            true to wanted.copy(alwaysOn = true)
        ).forEach { (autoConnect, state) ->
            updated(autoConnect, state)

            assertEquals("$autoConnect $state", 0, prepares.get())
            assertNull(shadowOf(app).nextStartedService)
        }
    }

    @Test
    fun `a proxy comes back without the VPN it never uses`() {
        updated(autoConnect = true, state = wanted.copy(proxy = true))

        assertEquals(0, prepares.get())
        assertEquals(AwgService::class.java.name, shadowOf(app).nextStartedService.component?.className)
    }

    @Test
    fun `a tunnel brought back asks for the VPN once`() {
        updated(autoConnect = true, state = wanted)

        assertEquals(1, prepares.get())
        assertEquals(AwgService::class.java.name, shadowOf(app).nextStartedService.component?.className)
    }

    @Test
    fun `a tunnel brought back says nobody pressed for it`() {
        updated(autoConnect = true, state = wanted)

        assertTrue(shadowOf(app).nextStartedService.getBooleanExtra(TunnelExtras.BY_ITSELF, false))
    }
}
