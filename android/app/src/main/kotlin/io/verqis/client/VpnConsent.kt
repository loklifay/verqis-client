package io.verqis.client

import android.app.AppOpsManager
import android.content.Context
import android.os.Process
import androidx.core.content.getSystemService
import io.verqis.client.service.TunnelStateDocument
import io.verqis.client.util.Log

private const val TAG = "VpnConsent"

/** `AppOpsManager.OPSTR_ACTIVATE_VPN`, a system API the SDK does not export. */
private const val OPSTR_ACTIVATE_VPN = "android:activate_vpn"

/**
 * Whether the person consented to this VPN, read without acting on it.
 *
 * Only for an answer nobody asked to connect for: `VpnService.prepare` on a consented app takes
 * the VPN from any other app holding it that is not always-on (`Vpn.prepare` in AOSP).
 */
fun vpnConsentGiven(context: Context): Boolean {
    val appOps = context.getSystemService<AppOpsManager>() ?: return false
    val mode = try {
        appOps.checkOpNoThrow(OPSTR_ACTIVATE_VPN, Process.myUid(), context.packageName)
    } catch (e: IllegalArgumentException) {
        Log.w(TAG, "The VPN consent cannot be read: ${e.message}")
        return false
    }
    return mode == AppOpsManager.MODE_ALLOWED
}

/** Whether the session [state] names starts without asking: a proxy never establishes an interface. */
fun startConsented(context: Context, state: TunnelStateDocument): Boolean = state.proxy || vpnConsentGiven(context)
