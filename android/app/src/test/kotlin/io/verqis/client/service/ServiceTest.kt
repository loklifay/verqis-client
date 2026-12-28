package io.verqis.client.service

import android.app.Application
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.NetworkCapabilities
import android.net.TrafficStats
import android.os.Build
import io.verqis.client.protocol.TunnelState
import org.junit.After
import org.junit.Before
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.shadows.ShadowLog
import org.robolectric.shadows.ShadowTrafficStats
import org.robolectric.shadows.ShadowVpnService

/** Without them the framework throws in a test, and the speed meter would end the service's watch over its state. */
@Implements(TrafficStats::class)
internal class ShadowInterfaceCounters : ShadowTrafficStats() {
    companion object {
        @JvmStatic
        @Implementation(minSdk = Build.VERSION_CODES.S)
        fun getRxBytes(@Suppress("UNUSED_PARAMETER") iface: String): Long = 0L

        @JvmStatic
        @Implementation(minSdk = Build.VERSION_CODES.S)
        fun getTxBytes(@Suppress("UNUSED_PARAMETER") iface: String): Long = 0L
    }
}

/** What every service test starts from: fake engines, consent given, the dependencies installed. */
@Config(shadows = [ShadowInterfaceCounters::class])
internal abstract class ServiceTest {
    protected lateinit var dependencies: FakeDependencies
    protected val app: Application get() = RuntimeEnvironment.getApplication()
    protected val awg: FakeEngine get() = Engines.awg
    protected val xray: FakeEngine get() = Engines.xray
    private val harnesses = mutableListOf<Harness<*>>()

    @Before
    fun setUpService() {
        ShadowLog.stream = System.out
        dependencies = FakeDependencies()
        TunnelServices.install(dependencies)
        Engines.resetAll()
        ShadowVpnService.setPrepareResult(null)
        TunnelStateFile.init(app)
    }

    @After
    fun tearDownService() {
        Engines.resetAll()
        harnesses.forEach { harness ->
            if (harness.state == TunnelState.CONNECTED || harness.state == TunnelState.CONNECTING) harness.disconnect()
            harness.destroy()
        }
        settle(50)
    }

    /**
     * Moves the clock a second at a time until [condition] holds. A tick of the health watch and the command it gives
     * run off the main thread in real time, so each one seen gets its while before the clock can bring the next.
     */
    protected fun stepUntil(what: String, condition: () -> Boolean) {
        var seen = awg.sampled.get() + xray.sampled.get()
        var steps = 0
        while (!condition() && steps++ < 300) {
            advance(1_000L)
            settle(10)
            val now = awg.sampled.get() + xray.sampled.get()
            if (now != seen) {
                seen = now
                settle(50)
            }
        }
        waitUntil(what, 2_000L, condition = condition)
    }

    /** The system's active network, read where no watcher runs. */
    protected fun deviceOn(capabilities: NetworkCapabilities, link: LinkProperties) {
        val manager = app.getSystemService(ConnectivityManager::class.java)
        val active = checkNotNull(manager.activeNetwork)
        shadowOf(manager).setNetworkCapabilities(active, capabilities)
        shadowOf(manager).setLinkProperties(active, link)
    }

    protected fun <S : TunnelService> keep(harness: Harness<S>): Harness<S> = harness.also { harnesses += it }

    protected fun awgService(bind: Boolean = true, register: Boolean = true) = keep(awgHarness(bind, register))

    protected fun xrayService(bind: Boolean = true, register: Boolean = true) = keep(xrayHarness(bind, register))
}
