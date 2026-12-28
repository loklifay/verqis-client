package io.verqis.client.flutter

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import io.verqis.client.flutter.pigeon.FlutterError
import io.verqis.client.protocol.TunnelState
import io.verqis.client.service.ChannelKeys
import io.verqis.client.service.HandedConfig
import io.verqis.client.service.MemoryHandoff
import io.verqis.client.service.ServiceAction
import io.verqis.client.service.ServiceEvent
import io.verqis.client.service.ServiceOwner
import io.verqis.client.service.TunnelExtras
import io.verqis.client.service.advance
import io.verqis.client.service.idle
import io.verqis.client.util.Prefs
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowVpnService

@RunWith(RobolectricTestRunner::class)
internal class TunnelPluginStartTest : TunnelPluginTest() {

    @Test
    fun `a port session starts without the consent`() {
        harness.attach()
        val window = harness.window()
        needConsent()

        val start = harness.call { start(PORT_CONFIG) }

        assertTrue(start.done)
        start.value
        assertNull(shadowOf(window.activity).nextStartedActivityForResult)
        assertEquals(listOf(ServiceOwner.AWG), harness.starts.map { it.first })
    }

    @Test
    fun `a tunnel still asks for the consent`() {
        harness.attach()
        val window = harness.window()
        needConsent()

        val start = harness.call { start(AWG_CONFIG) }

        assertFalse(start.done)
        assertEquals(CONSENT_REQUEST, shadowOf(window.activity).nextStartedActivityForResult.requestCode)
        assertTrue(harness.starts.isEmpty())
    }

    @Test
    fun `a consent after a stop does not raise the start it overtook`() {
        harness.attach()
        val window = harness.window()
        needConsent()
        val start = harness.call { start(AWG_CONFIG) }

        harness.plugin.stop(false)
        idle()
        assertTrue(window.result(CONSENT_REQUEST, Activity.RESULT_OK))

        assertTrue(start.done)
        start.value
        assertTrue(harness.starts.isEmpty())
    }

    @Test
    fun `a start after a stop waits on the dialog the overtaken one opened`() {
        harness.attach()
        val window = harness.window()
        needConsent()
        val first = harness.call { start(AWG_CONFIG) }
        assertEquals(CONSENT_REQUEST, shadowOf(window.activity).nextStartedActivityForResult.requestCode)
        harness.plugin.stop(false)
        idle()

        val second = harness.call { start(XRAY_CONFIG) }

        assertNull(shadowOf(window.activity).nextStartedActivityForResult)
        assertTrue(first.done)
        assertFalse(second.done)
        assertTrue(window.result(CONSENT_REQUEST, Activity.RESULT_OK))
        second.value
        assertEquals(listOf(ServiceOwner.XRAY), harness.starts.map { it.first })
    }

    @Test
    fun `a refusal of the dialog the overtaken start opened fails the start waiting on it`() {
        harness.attach()
        val window = harness.window()
        needConsent()
        harness.call { start(AWG_CONFIG) }
        harness.plugin.stop(false)
        idle()
        val second = harness.call { start(XRAY_CONFIG) }

        assertTrue(window.result(CONSENT_REQUEST, Activity.RESULT_CANCELED))

        assertEquals("permission_denied", second.errorCode)
        val third = harness.call { start(XRAY_CONFIG) }
        assertFalse(third.done)
        assertEquals(CONSENT_REQUEST, shadowOf(window.activity).nextStartedActivityForResult.requestCode)
    }

    @Test
    fun `a stop while the config is sealed leaves the start without a service`() {
        val handoff = MemoryHandoff()
        val sealing = HeldDispatcher()
        harness.plugin.handoff = { handoff }
        harness.plugin.sealing = sealing
        harness.attach()
        val start = harness.call { start(AWG_CONFIG) }

        harness.plugin.stop(false)
        sealing.release()
        idle()

        assertTrue(start.done)
        start.value
        assertTrue(harness.starts.isEmpty())
        assertTrue(handoff.configs.isEmpty())
    }

    @Test
    fun `a stop while the config is sealed leaves the start without the consent dialog`() {
        val handoff = MemoryHandoff()
        val sealing = HeldDispatcher()
        harness.plugin.handoff = { handoff }
        harness.plugin.sealing = sealing
        harness.attach()
        val window = harness.window()
        needConsent()
        val start = harness.call { start(AWG_CONFIG) }

        harness.plugin.stop(false)
        sealing.release()
        idle()

        assertTrue(start.done)
        start.value
        assertNull(shadowOf(window.activity).nextStartedActivityForResult)
        assertTrue(handoff.configs.isEmpty())
    }

    @Test
    fun `a start into another process after a switching stop leaves the hold to the new service`() {
        harness.attachedTo(harness.awg)

        harness.plugin.stop(true)
        harness.call { start(XRAY_CONFIG) }.value

        val stops = harness.awg.sent(ServiceAction.DISCONNECT)
        assertEquals(1, stops.size)
        assertTrue(stops.single().getBoolean(ChannelKeys.SWITCHING))
        val (owner, intent) = harness.starts.single()
        assertEquals(ServiceOwner.XRAY, owner)
        assertEquals(ServiceOwner.AWG.className, intent.getStringExtra(TunnelExtras.HELD_BY))
    }

    @Test
    fun `a start into another process after a plain stop names no hold`() {
        harness.attachedTo(harness.awg)

        harness.plugin.stop(false)
        harness.call { start(XRAY_CONFIG) }.value

        val stops = harness.awg.sent(ServiceAction.DISCONNECT)
        assertEquals(2, stops.size)
        assertTrue(stops[0].containsKey(ChannelKeys.SWITCHING))
        assertFalse(stops[0].getBoolean(ChannelKeys.SWITCHING))
        assertFalse(stops[1].containsKey(ChannelKeys.SWITCHING))
        assertFalse(harness.starts.single().second.hasExtra(TunnelExtras.HELD_BY))
    }

    @Test
    fun `a config without a family is refused without a dialog`() {
        harness.attach()
        val window = harness.window()
        needConsent()

        val unnamed = harness.call { start("""{"description":"x"}""") }
        val garbage = harness.call { start("не json") }

        assertEquals("invalid_config", unnamed.errorCode)
        assertEquals("invalid_config", garbage.errorCode)
        assertNull(shadowOf(window.activity).nextStartedActivityForResult)
    }

    @Test
    fun `a second start while the consent is asked is refused and the first waits on`() {
        harness.attach()
        harness.window()
        needConsent()
        val first = harness.call { start(AWG_CONFIG) }

        val second = harness.call { start(AWG_CONFIG) }

        assertEquals("already_running", second.errorCode)
        assertFalse(first.done)
    }

    @Test
    fun `a refused consent fails the start`() {
        harness.attach()
        val window = harness.window()
        needConsent()
        val start = harness.call { start(AWG_CONFIG) }

        assertTrue(window.result(CONSENT_REQUEST, Activity.RESULT_CANCELED))

        assertEquals("permission_denied", start.errorCode)
        assertTrue(harness.starts.isEmpty())
    }

    @Test
    fun `a granted consent raises the waiting start`() {
        harness.attach()
        val window = harness.window()
        needConsent()
        val start = harness.call { start(AWG_CONFIG) }

        window.result(CONSENT_REQUEST, Activity.RESULT_OK)

        start.value
        assertEquals(ServiceOwner.AWG, harness.starts.single().first)
    }

    @Test
    fun `results of other requests are left to their owners`() {
        harness.attach()
        val window = harness.window()

        assertFalse(window.result(7, Activity.RESULT_OK))
    }

    @Test
    fun `a consent without a window is refused`() {
        harness.attach()
        needConsent()

        val start = harness.call { start(AWG_CONFIG) }

        assertEquals("permission_denied", start.errorCode)
    }

    @Test
    fun `a recreated window takes the consent the old one asked for`() {
        harness.attach()
        val old = harness.window()
        needConsent()
        val start = harness.call { start(AWG_CONFIG) }

        harness.plugin.onDetachedFromActivityForConfigChanges()
        val recreated = FakeWindow.create()
        harness.plugin.onReattachedToActivityForConfigChanges(recreated)

        assertFalse(old.result(CONSENT_REQUEST, Activity.RESULT_OK))
        assertTrue("the old window still has a listener", old.permissionListeners.isEmpty())
        assertTrue(recreated.result(CONSENT_REQUEST, Activity.RESULT_OK))
        start.value
        assertEquals(ServiceOwner.AWG, harness.starts.single().first)
    }

    @Test
    fun `a window that goes for good refuses the waiting start`() {
        harness.attach()
        harness.window()
        needConsent()
        val start = harness.call { start(AWG_CONFIG) }

        harness.plugin.onDetachedFromActivity()
        idle()

        assertEquals("permission_denied", start.errorCode)
    }

    @Test
    fun `an engine that detaches refuses the waiting start`() {
        harness.attach()
        harness.window()
        needConsent()
        val start = harness.call { start(AWG_CONFIG) }

        harness.detach()

        assertEquals("permission_denied", start.errorCode)
    }

    @Test
    fun `the notification permission is asked once after the consent`() {
        harness.attach()
        val window = harness.window()

        harness.call { start(AWG_CONFIG) }.value
        idle()

        val asked = shadowOf(window.activity).lastRequestedPermission
        assertEquals(NOTIFICATION_REQUEST, asked.requestCode)
        assertEquals(listOf(Manifest.permission.POST_NOTIFICATIONS), asked.requestedPermissions.toList())
        assertTrue(Prefs.ui.read<Boolean>(Prefs.NOTIFICATION_PERMISSION_ASKED))

        val later = FakeWindow.create()
        harness.plugin.onAttachedToActivity(later)
        harness.call { start(AWG_CONFIG) }.value
        idle()
        assertNull(shadowOf(later.activity).lastRequestedPermission)
    }

    @Test
    fun `a notification request the window left before it was made is made in the next window`() {
        harness.attach()
        val gone = harness.window()
        needConsent()
        val start = harness.call { start(AWG_CONFIG) }
        gone.resultListeners.single().onActivityResult(CONSENT_REQUEST, Activity.RESULT_OK, null)
        harness.plugin.onDetachedFromActivity()
        idle()
        start.value
        assertNull(shadowOf(gone.activity).lastRequestedPermission)
        assertFalse(Prefs.ui.read<Boolean>(Prefs.NOTIFICATION_PERMISSION_ASKED))

        ShadowVpnService.setPrepareResult(null)
        val next = harness.window()
        harness.call { start(AWG_CONFIG) }.value
        idle()

        assertEquals(NOTIFICATION_REQUEST, shadowOf(next.activity).lastRequestedPermission.requestCode)
        assertTrue(Prefs.ui.read<Boolean>(Prefs.NOTIFICATION_PERMISSION_ASKED))
    }

    @Test
    @Config(sdk = [32])
    fun `the notification permission is not asked below Android 13`() {
        harness.attach()
        val window = harness.window()

        harness.call { start(AWG_CONFIG) }.value
        idle()

        assertNull(shadowOf(window.activity).lastRequestedPermission)
        assertFalse(Prefs.ui.read<Boolean>(Prefs.NOTIFICATION_PERMISSION_ASKED))
    }

    @Test
    fun `a granted notification permission is told to the service`() {
        harness.attachedTo(harness.awg)
        val window = harness.window()

        val taken = window.permissions(
            NOTIFICATION_REQUEST,
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            intArrayOf(PackageManager.PERMISSION_GRANTED)
        )

        assertTrue(taken)
        assertEquals(1, harness.awg.sent(ServiceAction.NOTIFICATION_PERMISSION_GRANTED).size)
    }

    @Test
    fun `a start of the attached service's family goes to it`() {
        harness.attachedTo(harness.awg)

        harness.call { start("""{"protocol":"wireguard","description":"Test"}""") }.value

        val connect = harness.awg.sent(ServiceAction.CONNECT).single()
        assertEquals("""{"protocol":"wireguard","description":"Test"}""", connect.getString(ChannelKeys.VPN_CONFIG))
        assertFalse(connect.getBoolean(ChannelKeys.BY_HAND))
        assertTrue(harness.starts.isEmpty())
    }

    @Test
    fun `a start without services launches the owner and binds to it alone`() {
        harness.attach()
        harness.startConnects = false

        harness.call { start(XRAY_CONFIG) }.value

        val (owner, intent) = harness.starts.single()
        assertEquals(ServiceOwner.XRAY, owner)
        assertEquals(XRAY_CONFIG, intent.getStringExtra(TunnelExtras.VPN_CONFIG))
        assertTrue(intent.hasExtra(TunnelExtras.BY_HAND))
        assertFalse(intent.getBooleanExtra(TunnelExtras.BY_HAND, true))
        assertEquals(setOf(ServiceOwner.XRAY), harness.system.owners())
        assertEquals(Context.BIND_AUTO_CREATE or Context.BIND_ABOVE_CLIENT, harness.system.flagsOf(ServiceOwner.XRAY))
    }

    @Test
    fun `a launch names the sealed config instead of carrying it`() {
        val handoff = MemoryHandoff()
        harness.plugin.handoff = { handoff }
        harness.attach()
        harness.startConnects = false

        harness.call { start(XRAY_CONFIG) }.value

        val (_, intent) = harness.starts.single()
        assertFalse(intent.hasExtra(TunnelExtras.VPN_CONFIG))
        assertEquals(XRAY_CONFIG, handoff.read(checkNotNull(intent.getStringExtra(ChannelKeys.CONFIG_NAME))))
    }

    @Test
    fun `a start to the attached service names the sealed config`() {
        val handoff = MemoryHandoff()
        harness.plugin.handoff = { handoff }
        harness.attachedTo(harness.awg)
        val config = """{"protocol":"wireguard","description":"Test"}"""

        harness.call { start(config) }.value

        val connect = harness.awg.sent(ServiceAction.CONNECT).single()
        assertNull(connect.getString(ChannelKeys.VPN_CONFIG))
        assertEquals(config, handoff.read(checkNotNull(connect.getString(ChannelKeys.CONFIG_NAME))))
    }

    @Test
    fun `a refused launch leaves no sealed config behind`() {
        val handoff = MemoryHandoff()
        harness.plugin.handoff = { handoff }
        harness.attach()
        harness.startRefused = true

        harness.call { start(XRAY_CONFIG) }

        assertTrue(handoff.configs.isEmpty())
    }

    @Test
    fun `a refused launch fails the start`() {
        harness.attach()
        harness.startRefused = true

        val start = harness.call { start(XRAY_CONFIG) }

        assertEquals("service_unavailable", start.errorCode)
    }

    @Test
    fun `a config too long to go inline is refused when nothing seals it, before any service`() {
        val handoff = MemoryHandoff().apply { refuses = true }
        harness.plugin.handoff = { handoff }
        harness.attachedTo(harness.awg)
        harness.awg.clear()

        val start = harness.call {
            start("""{"protocol":"xray","description":"${"x".repeat(HandedConfig.INLINE_BYTES)}"}""")
        }
        idle()

        assertEquals("request_too_large", start.errorCode)
        assertTrue(harness.starts.isEmpty())
        assertTrue(harness.awg.actions().isEmpty())
    }

    @Test
    fun `a binding refused after the launch stops the service and fails the start`() {
        harness.attach()
        harness.system.refused += ServiceOwner.XRAY

        val start = harness.call { start(XRAY_CONFIG) }

        assertEquals("service_unavailable", start.errorCode)
        assertEquals(listOf(ServiceOwner.XRAY to false), harness.stops)
    }

    @Test
    fun `a start the attached service did not take fails and asks for its state`() {
        harness.attachedTo(harness.awg)
        harness.awg.refuseParcelsOver(4_096)
        harness.awg.clear()

        val start = harness.call { start("""{"protocol":"awg","description":"${"x".repeat(8_192)}"}""") }
        idle()

        assertEquals("service_unavailable", start.errorCode)
        assertEquals(listOf(ServiceAction.REQUEST_STATUS), harness.awg.actions())
    }

    @Test
    fun `a stop the attached service did not take fails`() {
        harness.attachedTo(harness.awg)
        harness.awg.refuseParcelsOver(0)

        val stop = assertThrows(FlutterError::class.java) { harness.plugin.stop(false) }

        assertEquals("service_unavailable", stop.code)
    }

    @Test
    fun `a stop of a service that died meanwhile is not a failure`() {
        harness.attachedTo(harness.awg)
        harness.awg.dieUnderSenders()

        harness.plugin.stop(false)
    }

    @Test
    fun `a stop before the attachment reaches the launched service by itself`() {
        harness.attach()
        harness.startConnects = false
        harness.call { start(AWG_CONFIG) }.value

        harness.plugin.stop(true)

        assertEquals(listOf(ServiceOwner.AWG to true), harness.stops)
    }

    @Test
    fun `a launch never attached is stopped and reported`() {
        harness.attach()
        harness.listen()
        harness.startConnects = false
        harness.call { start(AWG_CONFIG) }.value

        advance(ATTACH_DEADLINE_MILLIS)

        assertEquals(listOf(ServiceOwner.AWG to false), harness.stops)
        assertTrue(harness.events().any { it is StreamEvent.Failure && it.code == "service_unavailable" })
        assertEquals("disconnected", harness.lastStatus()["state"])
        assertTrue(harness.system.bound.none { it.owner == ServiceOwner.AWG && it.flags != 0 })
    }

    @Test
    fun `a service that answers the binding with nothing is let go of`() {
        harness.attach()
        harness.startConnects = false
        harness.call { start(AWG_CONFIG) }.value
        val binding = harness.system.bound.single { it.owner == ServiceOwner.AWG && it.flags != 0 }

        binding.connection.onNullBinding(null)
        idle()

        assertEquals(listOf(ServiceOwner.AWG to false), harness.stops)
        assertTrue(harness.system.bound.none { it.connection === binding.connection })
    }

    @Test
    fun `an attachment in time keeps the launch`() {
        harness.attach()
        harness.startConnects = false
        harness.call { start(AWG_CONFIG) }.value
        harness.system.run(harness.awg)

        advance(ATTACH_DEADLINE_MILLIS)

        assertTrue(harness.stops.isEmpty())
    }

    @Test
    fun `a hand on the tunnel before any service goes with the next start only`() {
        harness.attach()

        harness.plugin.holdNetworkRules()
        harness.call { start(AWG_CONFIG) }.value
        idle()
        harness.awg.reply(ServiceEvent.STATUS, TunnelState.CONNECTED.status())
        harness.call { start(AWG_CONFIG) }.value

        assertTrue(harness.starts.single().second.getBooleanExtra(TunnelExtras.BY_HAND, false))
        assertFalse(harness.awg.sent(ServiceAction.CONNECT).single().getBoolean(ChannelKeys.BY_HAND))
    }

    @Test
    fun `commands between a launch and the attachment reach the service in order`() {
        harness.attach()
        harness.listen()
        harness.startConnects = false
        harness.call { start(AWG_CONFIG) }.value
        val published = harness.events().size

        harness.plugin.setDualPath("always")
        harness.plugin.pause(2_000_000)
        harness.plugin.stop(false)
        val question = harness.call { recentNames() }
        harness.system.run(harness.awg)

        assertEquals("a stop with a service on its way publishes nothing itself", published, harness.events().size)
        assertNull("questions still fail at once", question.value)
        assertEquals(
            listOf(
                ServiceAction.REGISTER_CLIENT,
                ServiceAction.DUAL_PATH,
                ServiceAction.PAUSE,
                ServiceAction.DISCONNECT,
                ServiceAction.SEND_STATISTICS,
                ServiceAction.REQUEST_STATUS
            ),
            harness.awg.actions()
        )
    }

    @Test
    fun `a stop while the binding is lost reaches the service that runs on`() {
        harness.attachedTo(harness.awg)
        harness.awg.status(TunnelState.CONNECTED)
        harness.system.running.clear()
        harness.system.bindingDied(ServiceOwner.AWG)

        harness.plugin.stop(false)

        assertEquals(listOf(ServiceOwner.AWG to false), harness.stops)
    }

    @Test
    fun `a stop told to a lost service does not reach the start after it`() {
        harness.attachedTo(harness.awg)
        harness.awg.status(TunnelState.CONNECTED)
        harness.system.running.clear()
        harness.system.bindingDied(ServiceOwner.AWG)
        harness.plugin.stop(false)
        harness.awg.clear()

        harness.call { start(AWG_CONFIG) }
        idle()

        assertEquals(ServiceOwner.AWG, harness.starts.single().first)
        assertTrue(ServiceAction.REGISTER_CLIENT in harness.awg.actions())
        assertFalse(ServiceAction.DISCONNECT in harness.awg.actions())
        assertEquals(1, harness.stops.size)
    }

    @Test
    fun `a lost service found again is stopped over its channel alone`() {
        harness.attachedTo(harness.awg)
        harness.awg.status(TunnelState.CONNECTED)
        harness.system.bindingDied(ServiceOwner.AWG)
        harness.awg.clear()

        harness.plugin.stop(false)
        idle()

        assertEquals(emptyList<Any>(), harness.stops)
        assertTrue(ServiceAction.DISCONNECT in harness.awg.actions())
    }

    @Test
    fun `a start of another engine stops the one whose binding is lost`() {
        harness.attachedTo(harness.awg)
        harness.awg.status(TunnelState.CONNECTED)
        harness.system.running.clear()
        harness.system.bindingDied(ServiceOwner.AWG)

        harness.call { start(XRAY_CONFIG) }

        assertEquals(listOf(ServiceOwner.AWG to false), harness.stops)
        assertEquals(ServiceOwner.XRAY, harness.starts.single().first)
    }
}
