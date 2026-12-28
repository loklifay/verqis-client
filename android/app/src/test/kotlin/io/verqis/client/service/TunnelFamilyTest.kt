package io.verqis.client.service

import android.app.ActivityManager
import android.app.ActivityManager.RunningAppProcessInfo
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import io.verqis.client.AwgService
import io.verqis.client.Ikev2Service
import io.verqis.client.XrayService
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf

@RunWith(RobolectricTestRunner::class)
internal class TunnelFamilyTest {

    private val context: Context get() = RuntimeEnvironment.getApplication()

    @Test
    fun `the families keep the order the state file numbers them by`() {
        assertEquals(
            listOf("wireguard", "awg", "local", "xray", "ssxray", "ikev2"),
            TunnelFamily.entries.map { it.protocol }
        )
        assertEquals(
            listOf("WireGuard", "AmneziaWG", "Local", "XRay", "SSXRay", "IKEv2"),
            TunnelFamily.entries.map { it.label }
        )
    }

    @Test
    fun `a config names its family without case and its owner with it`() {
        assertEquals(TunnelFamily.SSXRAY, TunnelFamily.ofConfig("""{"protocol":"SSXray"}"""))
        assertEquals(ServiceOwner.XRAY, TunnelFamily.ofConfig("""{"protocol":"ssxray"}""")?.owner)
        assertEquals(ServiceOwner.AWG, TunnelFamily.of("local")?.owner)
        assertEquals(ServiceOwner.IKEV2, TunnelFamily.of("ikev2")?.owner)
        assertNull(TunnelFamily.ofConfig("""{"protocol":"openvpn"}"""))
        assertNull(TunnelFamily.ofConfig("{not json"))
        assertNull(TunnelFamily.ofConfig(""))
    }

    @Test
    fun `xray and ssxray share one engine slot`() {
        assertTrue(TunnelFamily.XRAY.slot === TunnelFamily.SSXRAY.slot)
        assertFalse(TunnelFamily.WIREGUARD.slot === TunnelFamily.AWG.slot)
    }

    @Test
    fun `each owner has its process and every service class is listed once`() {
        assertEquals("${context.packageName}:verqisAwgService", ServiceOwner.AWG.processName(context))
        assertEquals("${context.packageName}:verqisXrayService", ServiceOwner.XRAY.processName(context))
        assertEquals("${context.packageName}:verqisIkev2Service", ServiceOwner.IKEV2.processName(context))
        assertEquals(listOf(AwgService::class.java, XrayService::class.java, Ikev2Service::class.java), ServiceOwner.serviceClasses)
        assertEquals(ServiceOwner.XRAY, ServiceOwner.ofClassName(XrayService::class.java.name))
        assertNull(ServiceOwner.ofClassName("AwgService"))
    }

    @Test
    fun `a tunnel process is alive only at the importance of a foreground service`() {
        val manager = shadowOf(context.getSystemService(ActivityManager::class.java))
        fun process(importance: Int) = RunningAppProcessInfo(ServiceOwner.AWG.processName(context), 1, null).also {
            it.importance = importance
        }

        manager.setProcesses(listOf(process(RunningAppProcessInfo.IMPORTANCE_FOREGROUND_SERVICE)))
        assertTrue(isTunnelProcessAlive(context, ServiceOwner.AWG))
        assertFalse(isTunnelProcessAlive(context, ServiceOwner.XRAY))

        manager.setProcesses(listOf(process(RunningAppProcessInfo.IMPORTANCE_CACHED)))
        assertFalse(isTunnelProcessAlive(context, ServiceOwner.AWG))
    }

    @Test
    fun `the owner is started in the foreground with what the caller adds`() {
        assertTrue(startTunnelService(context, ServiceOwner.XRAY) { putExtra(TunnelExtras.HELD_BY, "held") })

        val started = checkNotNull(shadowOf(RuntimeEnvironment.getApplication()).nextStartedService)
        assertEquals(XrayService::class.java.name, started.component?.className)
        assertEquals("held", started.getStringExtra(TunnelExtras.HELD_BY))
    }

    @Test
    fun `an internal receiver hears its actions and leaves twice without a word`() {
        val heard = mutableListOf<String>()
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                heard += intent.action.orEmpty()
            }
        }

        context.registerInternalReceiver(receiver, TunnelActions.CONNECT, TunnelActions.DISCONNECT)
        context.sendBroadcast(Intent(TunnelActions.DISCONNECT).setPackage(context.packageName))
        idle()
        context.unregisterInternalReceiver(receiver)
        context.unregisterInternalReceiver(receiver)
        context.sendBroadcast(Intent(TunnelActions.CONNECT).setPackage(context.packageName))
        idle()

        assertEquals(listOf(TunnelActions.DISCONNECT), heard)
    }
}
