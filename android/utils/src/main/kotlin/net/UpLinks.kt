package io.verqis.client.util

import android.content.Context
import android.net.ConnectivityManager
import android.net.ConnectivityManager.NetworkCallback
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkCapabilities.NET_CAPABILITY_INTERNET
import android.net.NetworkCapabilities.NET_CAPABILITY_NOT_METERED
import android.net.NetworkCapabilities.NET_CAPABILITY_NOT_VPN
import android.net.NetworkCapabilities.NET_CAPABILITY_VALIDATED
import android.net.NetworkRequest
import android.os.Handler
import io.verqis.client.util.Log
import io.verqis.client.util.NetworkTransport
import io.verqis.client.util.connectivityManager
import io.verqis.client.util.transportOf
import kotlin.LazyThreadSafetyMode.NONE

private const val TAG = "UpLinks"

/**
 * The kinds of link the device holds up, validated and open to this app, for [alternativeTransport].
 * A listen, not a request: hearing about a network keeps no radio up. Callbacks and readers are on
 * the main thread. [onChange] says only that the set of kinds, or what one costs, moved.
 */
class UpLinks(
    private val context: Context,
    private val onChange: () -> Unit
) {
    private data class Link(val transport: NetworkTransport, val metered: Boolean)

    private val links = mutableMapOf<Network, Link>()
    private val blocked = mutableSetOf<Network>()
    private var listening: NetworkCallback? = null

    private val open: Set<Link>
        get() = links.filterKeys { it !in blocked }.values.toSet()

    val transports: Set<NetworkTransport>
        get() = open.mapTo(mutableSetOf()) { it.transport }

    /** Whether a link of [kind] is up that the device does not count as metered. */
    fun freeOf(kind: NetworkTransport): Boolean = open.any { it.transport == kind && !it.metered }

    private val handler: Handler by lazy(NONE) {
        Handler(context.mainLooper)
    }

    private val connectivityManager: ConnectivityManager by lazy(NONE) { context.connectivityManager }

    private val registration: CallbackRetry by lazy(NONE) { CallbackRetry(handler, ::register) }

    /** A callback the system refuses is asked again until [stop]. */
    fun listen() {
        if (listening != null || registration.waiting) return
        registration.start()
    }

    private fun register(): Boolean {
        val callback = object : NetworkCallback() {
            override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) {
                if (listening !== this) return
                changing {
                    links[network] = Link(transportOf(capabilities), !capabilities.hasCapability(NET_CAPABILITY_NOT_METERED))
                }
            }

            override fun onBlockedStatusChanged(network: Network, isBlocked: Boolean) {
                if (listening !== this) return
                changing { if (isBlocked) blocked.add(network) else blocked.remove(network) }
            }

            override fun onLost(network: Network) {
                if (listening !== this) return
                changing {
                    links.remove(network)
                    blocked.remove(network)
                }
            }
        }
        val request = NetworkRequest.Builder()
            .addCapability(NET_CAPABILITY_INTERNET)
            .addCapability(NET_CAPABILITY_VALIDATED)
            .addCapability(NET_CAPABILITY_NOT_VPN)
            .build()
        return try {
            connectivityManager.registerNetworkCallback(request, callback, handler)
            listening = callback
            true
        } catch (e: Exception) {
            Log.e(TAG, "The links of the device cannot be heard yet, the second channel asks by kind alone: $e")
            false
        }
    }

    fun stop() {
        registration.cancel()
        val callback = listening ?: return
        listening = null
        links.clear()
        blocked.clear()
        try {
            connectivityManager.unregisterNetworkCallback(callback)
        } catch (e: Exception) {
            Log.e(TAG, "The listener of the links was already gone: $e")
        }
    }

    private fun changing(change: () -> Unit) {
        val before = open
        change()
        if (open != before) onChange()
    }
}
