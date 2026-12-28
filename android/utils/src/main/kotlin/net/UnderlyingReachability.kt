package io.verqis.client.util

import android.content.Context
import android.net.ConnectivityManager
import android.net.ConnectivityManager.NetworkCallback
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkCapabilities.NET_CAPABILITY_INTERNET
import android.net.NetworkRequest
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.content.getSystemService
import io.verqis.client.util.Log
import io.verqis.client.util.Reachability
import io.verqis.client.util.reachability

private const val TAG = "UnderlyingReachability"

/**
 * Under a tunnel `activeNetwork` is the tunnel, which the system never probes. The default request
 * leaves VPNs out and only listens, as `requestNetwork` would keep a mobile link up. [onChange] runs
 * on the main thread, only on a change. [onLinks] hears every change of a network's addresses and a loss.
 */
class UnderlyingReachability(
    context: Context,
    private val onLinks: () -> Unit = {},
    private val onChange: (Reachability) -> Unit
) {
    private val connectivityManager = context.getSystemService<ConnectivityManager>()
    private val handler = Handler(Looper.getMainLooper())
    private val answers = mutableMapOf<Network, Reachability>()

    /** From Android 10 a network's first callbacks end with whether this app may use it, until then it is skipped. */
    private val usable = mutableMapOf<Network, Boolean>()
    private var bound = false
    private val registration = CallbackRetry(handler, ::register)

    var answer: Reachability = Reachability.UNKNOWN
        private set

    private val callback = object : NetworkCallback() {
        override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) {
            answers[network] = capabilities.reachability()
            settle()
        }

        override fun onBlockedStatusChanged(network: Network, blocked: Boolean) {
            usable[network] = !blocked
            settle()
        }

        override fun onLinkPropertiesChanged(network: Network, linkProperties: LinkProperties) = onLinks()

        override fun onLost(network: Network) {
            answers.remove(network)
            usable.remove(network)
            settle()
            onLinks()
        }
    }

    fun bind() {
        if (connectivityManager == null || bound || registration.waiting) return
        registration.start()
    }

    private fun register(): Boolean {
        val manager = connectivityManager ?: return true
        val request = NetworkRequest.Builder().addCapability(NET_CAPABILITY_INTERNET).build()
        return try {
            manager.registerNetworkCallback(request, callback, handler)
            bound = true
            true
        } catch (e: RuntimeException) {
            // Over the callback quota, the active network is right while no tunnel is up.
            Log.w(TAG, "Not watching the networks under the tunnel yet: $e")
            false
        }
    }

    fun unbind() {
        registration.cancel()
        if (!bound) return
        connectivityManager?.unregisterNetworkCallback(callback)
        bound = false
        answers.clear()
        usable.clear()
        answer = Reachability.UNKNOWN
    }

    /** A portal only explains why nothing validated: mobile data carrying beside it is internet. */
    private fun settle() {
        val known = answers.filterKeys { Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || it in usable }
        if (known.isEmpty() && answers.isNotEmpty()) return
        val counted = known.map { (network, reachability) -> counted(network, reachability) }
        val next = when {
            Reachability.VALIDATED in counted -> Reachability.VALIDATED
            Reachability.PORTAL in counted -> Reachability.PORTAL
            else -> Reachability.UNVALIDATED
        }
        if (next == answer) return
        answer = next
        onChange(next)
    }

    /** A network validated for the system but closed to this app carries nothing of the tunnel's. */
    private fun counted(network: Network, reachability: Reachability): Reachability =
        if (reachability == Reachability.VALIDATED && usable[network] == false) Reachability.UNVALIDATED else reachability
}
