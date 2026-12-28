package io.verqis.client

import android.app.Activity
import android.app.AlertDialog
import android.app.KeyguardManager
import android.content.DialogInterface
import android.content.Intent
import android.provider.Settings
import io.verqis.client.service.TunnelExtras
import io.verqis.client.service.TunnelFamily
import io.verqis.client.service.TunnelService
import io.verqis.client.service.idle
import io.verqis.client.service.startTunnelService
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.android.controller.ActivityController
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowAlertDialog
import org.robolectric.shadows.ShadowToast
import org.robolectric.shadows.ShadowVpnService

@RunWith(RobolectricTestRunner::class)
internal class VpnConsentActivityTest {

    private val app get() = RuntimeEnvironment.getApplication()
    private val consent = Intent("android.net.vpn.SETUP_VPN")

    @Before
    fun noConsentYet() {
        ShadowVpnService.setPrepareResult(consent)
    }

    @After
    fun reset() {
        ShadowVpnService.setPrepareResult(null)
        VpnConsentActivity.startService = ::startTunnelService
        VpnConsentActivity.locked = { it.getSystemService(KeyguardManager::class.java).isKeyguardLocked }
    }

    private fun screen(family: TunnelFamily?, systemConsent: Intent? = null, attempt: Long = 0L): ActivityController<VpnConsentActivity> {
        val intent = Intent()
            .setClassName(app, TunnelService.CONSENT_ACTIVITY)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            .putExtra(TunnelExtras.CONSENT_ATTEMPT, attempt)
        family?.let { intent.putExtra(TunnelExtras.PROTOCOL, it) }
        systemConsent?.let { intent.putExtra(TunnelExtras.SYSTEM_CONSENT, it) }
        return Robolectric.buildActivity(VpnConsentActivity::class.java, intent)
    }

    private fun open(family: TunnelFamily?, systemConsent: Intent? = null, attempt: Long = 0L): VpnConsentActivity =
        screen(family, systemConsent, attempt).create().get().also { idle() }

    /** As a turn of the device does it: the dialog the first screen showed goes with it. */
    private fun recreated(screen: ActivityController<VpnConsentActivity>): VpnConsentActivity {
        ShadowAlertDialog.reset()
        return screen.recreate().get().also { idle() }
    }

    private fun answer(screen: Activity, resultCode: Int) {
        val asked = shadowOf(screen).nextStartedActivityForResult
        shadowOf(screen).receiveResult(asked.intent, resultCode, null)
        idle()
    }

    @Test
    fun `the service names this screen`() {
        assertEquals(VpnConsentActivity::class.java.name, TunnelService.CONSENT_ACTIVITY)
    }

    @Test
    fun `a locked screen is asked once it is unlocked, and only once`() {
        shadowOf(app.getSystemService(KeyguardManager::class.java)).setKeyguardLocked(true)

        val screen = open(TunnelFamily.AWG)
        assertNull(shadowOf(screen).nextStartedActivityForResult)

        app.sendBroadcast(Intent(Intent.ACTION_USER_PRESENT))
        idle()
        val asked = shadowOf(screen).nextStartedActivityForResult
        assertEquals(consent.action, asked.intent.action)
        app.sendBroadcast(Intent(Intent.ACTION_USER_PRESENT))
        idle()
        assertNull(shadowOf(screen).nextStartedActivityForResult)

        shadowOf(screen).receiveResult(asked.intent, Activity.RESULT_OK, null)
        idle()

        assertEquals(app.getString(R.string.vpnGranted), ShadowToast.getTextOfLatestToast())
        val started = shadowOf(app).nextStartedService
        assertEquals(AwgService::class.java.name, started.component?.className)
        assertTrue(started.getBooleanExtra(TunnelExtras.AFTER_PERMISSION_CHECK, false))
        assertTrue(screen.isFinishing)
    }

    @Test
    fun `an unlock before the wait for it began asks at once, and only once`() {
        val reads = mutableListOf(true, false)
        VpnConsentActivity.locked = { reads.removeFirstOrNull() ?: false }

        val screen = open(TunnelFamily.AWG)

        assertEquals(consent.action, shadowOf(screen).nextStartedActivityForResult.intent.action)
        app.sendBroadcast(Intent(Intent.ACTION_USER_PRESENT))
        idle()
        assertNull(shadowOf(screen).nextStartedActivityForResult)
    }

    @Test
    fun `a consent names back the attempt it was asked for`() {
        ShadowVpnService.setPrepareResult(null)

        open(TunnelFamily.AWG, attempt = 42L)

        assertEquals(42L, shadowOf(app).nextStartedService.getLongExtra(TunnelExtras.CONSENT_ATTEMPT, 0L))
    }

    @Test
    fun `a consent already given starts the family's service without a dialog`() {
        ShadowVpnService.setPrepareResult(null)

        val screen = open(TunnelFamily.XRAY)

        assertNull(shadowOf(screen).nextStartedActivityForResult)
        assertEquals(app.getString(R.string.vpnGranted), ShadowToast.getTextOfLatestToast())
        assertEquals(XrayService::class.java.name, shadowOf(app).nextStartedService.component?.className)
        assertTrue(screen.isFinishing)
    }

    @Test
    fun `without a family the app opens`() {
        ShadowVpnService.setPrepareResult(null)

        val screen = open(null)

        val opened = shadowOf(screen).nextStartedActivity
        assertEquals(Intent.ACTION_MAIN, opened.action)
        assertTrue(opened.flags and Intent.FLAG_ACTIVITY_NEW_TASK != 0)
        assertNull(shadowOf(app).nextStartedService)
    }

    @Test
    fun `a refusal explains itself and offers the VPN settings`() {
        val screen = open(TunnelFamily.AWG)

        answer(screen, Activity.RESULT_CANCELED)

        val dialog = ShadowAlertDialog.getLatestAlertDialog() as AlertDialog
        assertTrue(dialog.isShowing)
        assertEquals(app.getString(R.string.vpnSetupFailed), shadowOf(dialog).title)
        dialog.getButton(DialogInterface.BUTTON_NEUTRAL).performClick()
        idle()
        assertEquals(Settings.ACTION_VPN_SETTINGS, shadowOf(screen).nextStartedActivity.action)
        dialog.dismiss()
        idle()
        assertTrue(screen.isFinishing)
        assertNull(shadowOf(app).nextStartedService)
    }

    @Test
    fun `a refusal is explained again on a recreated screen`() {
        val controller = screen(TunnelFamily.AWG).setup()
        answer(controller.get(), Activity.RESULT_CANCELED)

        val screen = recreated(controller)

        val dialog = ShadowAlertDialog.getLatestAlertDialog() as AlertDialog
        assertTrue(dialog.isShowing)
        assertEquals(app.getString(R.string.vpnSetupFailedMessage), shadowOf(dialog).message)
        assertNull(shadowOf(screen).nextStartedActivityForResult)
        assertFalse(screen.isFinishing)
        dialog.dismiss()
        idle()
        assertTrue(screen.isFinishing)
    }

    @Test
    fun `a start offered again after the consent is offered on a recreated screen too`() {
        var refused = true
        VpnConsentActivity.startService = { context, owner, extras -> !refused && startTunnelService(context, owner, extras) }
        val controller = screen(TunnelFamily.AWG).setup()
        answer(controller.get(), Activity.RESULT_OK)

        val screen = recreated(controller)

        val dialog = ShadowAlertDialog.getLatestAlertDialog() as AlertDialog
        assertTrue(dialog.isShowing)
        assertEquals(app.getString(R.string.vpnStartRefusedMessage), shadowOf(dialog).message)
        assertNull(shadowOf(app).nextStartedService)
        refused = false
        dialog.getButton(DialogInterface.BUTTON_POSITIVE).performClick()
        idle()
        assertEquals(AwgService::class.java.name, shadowOf(app).nextStartedService.component?.className)
        assertTrue(screen.isFinishing)
    }

    @Test
    fun `an IKEv2 profile asks with its own consent`() {
        ShadowVpnService.setPrepareResult(null)
        val profile = Intent("android.net.vpn.PROFILE_CONSENT")

        val screen = open(TunnelFamily.IKEV2, profile)

        val asked = shadowOf(screen).nextStartedActivityForResult
        assertEquals(profile.action, asked.intent.action)
        shadowOf(screen).receiveResult(asked.intent, Activity.RESULT_OK, null)
        idle()
        assertEquals(Ikev2Service::class.java.name, shadowOf(app).nextStartedService.component?.className)
    }

    @Test
    fun `a start the system refused after the consent is offered again`() {
        ShadowVpnService.setPrepareResult(null)
        var refused = true
        VpnConsentActivity.startService = { context, owner, extras -> !refused && startTunnelService(context, owner, extras) }

        val screen = open(TunnelFamily.AWG)

        val dialog = ShadowAlertDialog.getLatestAlertDialog() as AlertDialog
        assertTrue(dialog.isShowing)
        assertEquals(app.getString(R.string.vpnStartRefusedMessage), shadowOf(dialog).message)
        assertNull(ShadowToast.getTextOfLatestToast())
        assertFalse(screen.isFinishing)

        dialog.getButton(DialogInterface.BUTTON_POSITIVE).performClick()
        idle()
        assertTrue(dialog.isShowing)
        assertNull(shadowOf(app).nextStartedService)

        refused = false
        dialog.getButton(DialogInterface.BUTTON_POSITIVE).performClick()
        idle()
        assertEquals(AwgService::class.java.name, shadowOf(app).nextStartedService.component?.className)
        assertEquals(app.getString(R.string.vpnGranted), ShadowToast.getTextOfLatestToast())
        assertTrue(screen.isFinishing)
    }
}
