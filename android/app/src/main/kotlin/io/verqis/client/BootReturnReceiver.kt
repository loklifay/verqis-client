package io.verqis.client

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import io.verqis.client.service.TunnelStateFile
import io.verqis.client.util.Log

private const val TAG = "BootReturnReceiver"

/** Brings back after a reboot or an update the tunnel that was wanted up, as the desktop service does. */
class BootReturnReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action ?: return
        if (action !in BOOT_RETURN_ACTIONS) return
        actInBackground(context, TAG, action) { returnTunnel(it, action) }
    }

    /** An unreadable state file throws rather than passing for a tunnel nobody wanted. */
    private suspend fun returnTunnel(context: Context, action: String) {
        val state = TunnelStateFile.readOrThrow()
        val decision = decideBootReturn(action, AutoConnectStore.get().enabled, state, startConsented(context, state))
        if (decision != BootReturn.RAISE) {
            Log.i(TAG, "The tunnel stays down after $action: ${decision.name}")
            return
        }
        Log.i(TAG, "Bringing the tunnel back after $action")
        when (val outcome = RemoteTunnelControl(context).connect(byItself = true)) {
            RemoteOutcome.START_REFUSED -> Log.w(TAG, "The system refused to start the tunnel service")
            RemoteOutcome.STARTING, RemoteOutcome.ALREADY_UP -> Unit
            else -> Log.w(TAG, "The tunnel was not brought back: ${outcome.name}")
        }
    }
}
