package io.verqis.client.util

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.ConnectivityManager.NetworkCallback
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkCapabilities.NET_CAPABILITY_INTERNET
import android.net.NetworkRequest
import android.net.wifi.WifiInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.annotation.RequiresApi
import androidx.core.content.ContextCompat
import androidx.core.content.getSystemService
import io.verqis.client.util.Log
import io.verqis.client.util.NetworkFingerprint
import io.verqis.client.util.NetworkTransport
import io.verqis.client.util.connectivityManager
import io.verqis.client.util.fingerprintOf
import io.verqis.client.util.transportOf
import kotlin.LazyThreadSafetyMode.NONE

private const val TAG = "UnderlyingNetwork"

// WifiManager.UNKNOWN_SSID is public only since Android 11, the value is older.
private const val UNKNOWN_SSID = "<unknown ssid>"

data class SeenNetwork(val fingerprint: NetworkFingerprint, val name: String?, val metered: Boolean)

/**
 * Under a tunnel `activeNetwork` is the VPN, whose subnet identifies the server. Watched, not requested,
 * as a request keeps a link alive. Shared by its consumers, each binding and unbinding once on the main
 * thread, and a refused watch is asked again until the last one leaves.
 */
class UnderlyingNetwork(private val context: Context) {

    private val seen = LinkedHashMap<Network, NetworkCapabilities>()

    /** Under [seen]'s lock. Below Android 10 the system never says, and every network counts as open. */
    private val blocked = HashSet<Network>()
    private var consumers = 0
    private var registered = false
    private val registration: CallbackRetry by lazy(NONE) { CallbackRetry(Handler(Looper.getMainLooper()), ::register) }

    private val connectivityManager: ConnectivityManager by lazy(NONE) { context.connectivityManager }

    /** The SSID arrives only with `FLAG_INCLUDE_LOCATION_INFO` (Android 12+), below it from [WifiManager]. */
    private inner class Watcher : NetworkCallback {
        constructor() : super()

        @RequiresApi(Build.VERSION_CODES.S)
        constructor(flags: Int) : super(flags)

        override fun onCapabilitiesChanged(network: Network, networkCapabilities: NetworkCapabilities) {
            synchronized(seen) { seen[network] = networkCapabilities }
        }

        override fun onBlockedStatusChanged(network: Network, isBlocked: Boolean) {
            synchronized(seen) { if (isBlocked) blocked.add(network) else blocked.remove(network) }
        }

        override fun onLost(network: Network) {
            synchronized(seen) {
                seen.remove(network)
                blocked.remove(network)
            }
        }
    }

    private val callback: NetworkCallback by lazy(NONE) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            Watcher(NetworkCallback.FLAG_INCLUDE_LOCATION_INFO)
        } else {
            Watcher()
        }
    }

    private val request: NetworkRequest by lazy(NONE) {
        // The builder adds `NOT_VPN` by itself, which is the point of watching here.
        NetworkRequest.Builder().addCapability(NET_CAPABILITY_INTERNET).build()
    }

    fun bind() {
        if (consumers++ > 0) return
        Log.d(TAG, "Watch the network under the tunnel")
        registration.start()
    }

    private fun register(): Boolean = try {
        connectivityManager.registerNetworkCallback(request, callback)
        registered = true
        true
    } catch (e: RuntimeException) {
        Log.w(TAG, "Not watching the network under the tunnel yet: ${e.javaClass.simpleName}")
        false
    }

    fun unbind() {
        if (consumers == 0 || --consumers > 0) return
        registration.cancel()
        if (!registered) return
        registered = false
        Log.d(TAG, "Stop watching the network under the tunnel")
        connectivityManager.unregisterNetworkCallback(callback)
        synchronized(seen) {
            seen.clear()
            blocked.clear()
        }
    }

    /**
     * Ranked as the system routes: a phone on Wi-Fi keeps a mobile network for calls, and
     * «whichever changed last» would stamp a Wi-Fi run `cellular`.
     */
    private val chosen: Pair<Network, NetworkCapabilities>?
        get() = ranked(openOnly = false)

    private fun ranked(openOnly: Boolean): Pair<Network, NetworkCapabilities>? =
        synchronized(seen) { seen.entries.filter { !openOnly || it.key !in blocked }.map { it.key to it.value } }
            .maxByOrNull { (_, capabilities) -> rankOf(capabilities) }

    /** What a socket of this app reaches past any tunnel, null under a tunnel until one is heard. */
    val network: Network?
        get() = ranked(openOnly = true)?.first ?: connectivityManager.activeNetwork?.takeIf { active ->
            !closedToThisApp(active) && connectivityManager.getNetworkCapabilities(active)
                ?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == false
        }

    /** The network [handle] names while the device is still attached to it and it is open to this app. */
    fun attached(handle: Long): Network? =
        (synchronized(seen) { seen.keys.firstOrNull { it.networkHandle == handle } }
            ?: connectivityManager.activeNetwork?.takeIf { it.networkHandle == handle })
            ?.takeUnless(::closedToThisApp)

    private fun closedToThisApp(network: Network): Boolean = synchronized(seen) { network in blocked }

    /**
     * The active-network fallback covers the first moments after launch and is null under a tunnel.
     * The name is null without the permission.
     */
    fun seen(): SeenNetwork? {
        val chosen = chosen
        val network = chosen?.first ?: connectivityManager.activeNetwork ?: return null
        val capabilities = chosen?.second ?: connectivityManager.getNetworkCapabilities(network) ?: return null
        val fingerprint = fingerprintOf(capabilities, connectivityManager.getLinkProperties(network)) ?: return null
        return SeenNetwork(
            fingerprint,
            nameOf(chosen?.second),
            metered = !capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
        )
    }

    private fun nameOf(capabilities: NetworkCapabilities?): String? {
        if (!hasNamePermission(context)) return null
        val info = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            capabilities?.transportInfo as? WifiInfo
        } else {
            legacyWifiInfo()
        }
        return info?.ssid?.trim('"')?.takeIf { it.isNotBlank() && it != UNKNOWN_SSID }
    }

    @Suppress("DEPRECATION")
    private fun legacyWifiInfo(): WifiInfo? =
        context.getSystemService<WifiManager>()?.connectionInfo
}

private fun rankOf(capabilities: NetworkCapabilities): Int = networkRank(
    transportOf(capabilities),
    capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
)

internal fun networkRank(transport: NetworkTransport, validated: Boolean): Int {
    val carries = if (validated) 10 else 0
    val kind = when (transport) {
        NetworkTransport.ETHERNET -> 4
        NetworkTransport.WIFI -> 3
        NetworkTransport.CELLULAR -> 2
        NetworkTransport.OTHER -> 1
    }
    return carries + kind
}

/** Android 13 replaced location with a nearby-devices permission that carries no location. */
fun namePermission(): String =
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        Manifest.permission.NEARBY_WIFI_DEVICES
    } else {
        Manifest.permission.ACCESS_FINE_LOCATION
    }

/** Some Android 12 releases ignore a precise-location request that does not name the approximate one. */
fun namePermissionRequest(): Array<String> =
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        arrayOf(Manifest.permission.NEARBY_WIFI_DEVICES)
    } else {
        arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION)
    }

fun hasNamePermission(context: Context): Boolean =
    ContextCompat.checkSelfPermission(context, namePermission()) == PackageManager.PERMISSION_GRANTED

/**
 * A name can be had only below Android 13. The SSID is location-gated, the location permissions are
 * capped at API 32, and the nearby-devices permission that replaces them carries no location.
 */
fun networkNamesSupported(): Boolean =
    Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU
