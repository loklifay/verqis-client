package io.verqis.client.flutter

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import io.verqis.client.service.registerInternalReceiver
import io.verqis.client.service.unregisterInternalReceiver

/** Both, hidden: the tethering one is deprecated for a callback only the system may register. */
internal val TETHERING_ACTIONS = arrayOf(
    "android.net.conn.TETHER_STATE_CHANGED",
    "android.net.wifi.WIFI_AP_STATE_CHANGED",
)

/** The phone's hotspot and USB tethering are no network `ConnectivityManager` lists, so changes come from here. */
internal class TetheringWatch(private val context: Context, private val onChange: () -> Unit) {
    private var bound = false

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = onChange()
    }

    fun bind() {
        if (bound) return
        context.registerInternalReceiver(receiver, *TETHERING_ACTIONS)
        bound = true
    }

    fun unbind() {
        if (!bound) return
        bound = false
        context.unregisterInternalReceiver(receiver)
    }
}
