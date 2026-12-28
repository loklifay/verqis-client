package io.verqis.client

import android.app.Activity
import android.app.AlertDialog
import android.app.KeyguardManager
import android.content.ActivityNotFoundException
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.widget.Toast
import androidx.annotation.VisibleForTesting
import androidx.core.content.getSystemService
import io.verqis.client.service.ServiceOwner
import io.verqis.client.service.TunnelExtras
import io.verqis.client.service.TunnelFamily
import io.verqis.client.service.consentDialogTheme
import io.verqis.client.service.registerInternalReceiver
import io.verqis.client.service.startTunnelService
import io.verqis.client.service.unregisterInternalReceiver
import io.verqis.client.util.Log

private const val TAG = "VpnConsentActivity"
private const val CONSENT_REQUEST = 1

private const val PHASE = "phase"

/** What a recreated screen shows again: the system's dialog answers the new screen itself, the own ones do not. */
private enum class Phase { ASKED, REFUSED, NOT_RAISED }

/**
 * The VPN consent for those without a window of their own: the tunnel service and the tile. It
 * opens the system dialog, and on a locked screen only once the person unlocked it.
 */
class VpnConsentActivity : Activity() {

    private var family: TunnelFamily? = null
    private var consent: Intent? = null
    private var phase: Phase? = null
    private var dialog: AlertDialog? = null
    private var waitingForUnlock = false

    private val unlocked = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (!waitingForUnlock) return
            stopWaitingForUnlock()
            ask()
        }
    }

    override fun attachBaseContext(newBase: Context) {
        super.attachBaseContext(newBase.localized())
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        family = familyOf(intent)
        when (savedInstanceState?.getString(PHASE)?.let(Phase::valueOf)) {
            Phase.ASKED -> phase = Phase.ASKED
            Phase.REFUSED -> explainRefusal()
            Phase.NOT_RAISED -> notRaised()
            null -> askOrRaise()
        }
    }

    /** An unlock between the first read and the registration is told to nobody, hence the second read. */
    private fun askOrRaise() {
        // An IKEv2 profile has a consent of its own, apart from VpnService's.
        val needed = systemConsentOf(intent) ?: VpnService.prepare(applicationContext)
        if (needed == null) {
            granted()
            return
        }
        consent = needed
        if (locked(this)) {
            waitingForUnlock = true
            registerInternalReceiver(unlocked, Intent.ACTION_USER_PRESENT)
            if (locked(this)) return
            stopWaitingForUnlock()
        }
        ask()
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        phase?.let { outState.putString(PHASE, it.name) }
    }

    override fun onDestroy() {
        stopWaitingForUnlock()
        dialog?.run {
            setOnDismissListener(null)
            dismiss()
        }
        super.onDestroy()
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != CONSENT_REQUEST) return
        if (resultCode == RESULT_OK) granted() else refused(resultCode)
    }

    private fun stopWaitingForUnlock() {
        if (!waitingForUnlock) return
        waitingForUnlock = false
        unregisterInternalReceiver(unlocked)
    }

    private fun ask() {
        val intent = consent ?: return
        phase = Phase.ASKED
        try {
            startActivityForResult(intent, CONSENT_REQUEST)
        } catch (e: ActivityNotFoundException) {
            Log.e(TAG, "The consent dialog did not open: ${e.javaClass.simpleName}")
            refused(RESULT_CANCELED)
        }
    }

    private fun granted() {
        if (!raise()) {
            notRaised()
            return
        }
        Toast.makeText(this, R.string.vpnGranted, Toast.LENGTH_LONG).show()
        finish()
    }

    /** The service raises the last config itself. Without a family the app decides what to raise. */
    private fun raise(): Boolean {
        val chosen = family ?: return openApp()
        return startService(applicationContext, chosen.owner) {
            putExtra(TunnelExtras.AFTER_PERMISSION_CHECK, true)
            putExtra(TunnelExtras.CONSENT_ATTEMPT, intent.getLongExtra(TunnelExtras.CONSENT_ATTEMPT, 0L))
        }
    }

    private fun openApp(): Boolean = try {
        startActivity(appLaunchIntent().addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        true
    } catch (e: ActivityNotFoundException) {
        Log.e(TAG, "The app did not open: ${e.javaClass.simpleName}")
        false
    }

    /** The consent stands, so the press is offered again rather than lost, until it works or is dismissed. */
    private fun notRaised() {
        phase = Phase.NOT_RAISED
        val builder = AlertDialog.Builder(this, consentDialogTheme(this))
            .setTitle(R.string.vpnSetupFailed)
            .setMessage(R.string.vpnStartRefusedMessage)
            .setPositiveButton(R.string.vpnStartAgain, null)
            .setOnDismissListener { finish() }
        if (family != null) builder.setNeutralButton(R.string.vpnOpenApp) { _, _ -> openApp() }
        val shown = builder.show()
        dialog = shown
        shown.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener {
            if (raise()) {
                Toast.makeText(this, R.string.vpnGranted, Toast.LENGTH_LONG).show()
                shown.dismiss()
            }
        }
    }

    private fun refused(resultCode: Int) {
        Log.w(TAG, "The VPN consent was refused with $resultCode")
        explainRefusal()
    }

    private fun explainRefusal() {
        phase = Phase.REFUSED
        dialog = AlertDialog.Builder(this, consentDialogTheme(this))
            .setTitle(R.string.vpnSetupFailed)
            .setMessage(R.string.vpnSetupFailedMessage)
            .setPositiveButton(R.string.ok, null)
            .setNeutralButton(R.string.openVpnSettings) { _, _ -> openVpnSettings() }
            .setOnDismissListener { finish() }
            .show()
    }

    private fun openVpnSettings() {
        try {
            startActivity(Intent(Settings.ACTION_VPN_SETTINGS))
        } catch (e: ActivityNotFoundException) {
            Log.e(TAG, "The VPN settings did not open: ${e.javaClass.simpleName}")
        }
    }

    private fun familyOf(intent: Intent): TunnelFamily? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getSerializableExtra(TunnelExtras.PROTOCOL, TunnelFamily::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getSerializableExtra(TunnelExtras.PROTOCOL) as? TunnelFamily
        }

    internal companion object {
        /** Robolectric's `startForegroundService` never refuses, so a test refuses through this. */
        @VisibleForTesting
        var startService: (Context, ServiceOwner, Intent.() -> Unit) -> Boolean = ::startTunnelService

        /** Robolectric's keyguard cannot unlock between two reads without telling the receiver. */
        @VisibleForTesting
        var locked: (Context) -> Boolean = { it.getSystemService<KeyguardManager>()?.isKeyguardLocked == true }
    }

    private fun systemConsentOf(intent: Intent): Intent? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(TunnelExtras.SYSTEM_CONSENT, Intent::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra(TunnelExtras.SYSTEM_CONSENT)
        }
}
