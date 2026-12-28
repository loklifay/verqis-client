package io.verqis.client.util

import android.annotation.SuppressLint
import android.content.Context
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Build
import java.net.Inet4Address
import java.net.InetAddress
import java.net.NetworkInterface
import java.net.SocketException

/** Where the manager is not optional, a null is a state error with a name. */
val Context.connectivityManager: ConnectivityManager
    get() = getSystemService(ConnectivityManager::class.java)
        ?: error("ConnectivityManager is unavailable in this context")

/** The names reach Dart as they are. */
enum class Reachability(val wireName: String) {
    UNKNOWN("unknown"),
    VALIDATED("validated"),
    UNVALIDATED("unvalidated"),
    PORTAL("portal")
}

/** `VALIDATED` is a probe's verdict, a captive portal has addresses and routes as well. */
fun NetworkCapabilities.reachability(): Reachability = when {
    hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) -> Reachability.VALIDATED
    hasCapability(NetworkCapabilities.NET_CAPABILITY_CAPTIVE_PORTAL) -> Reachability.PORTAL
    else -> Reachability.UNVALIDATED
}

internal interface Connectivity {
    val activeNetwork: Network?
    fun capabilities(network: Network): NetworkCapabilities?
    fun linkProperties(network: Network): LinkProperties?
}

private class SystemConnectivity(private val manager: ConnectivityManager) : Connectivity {
    override val activeNetwork: Network? get() = manager.activeNetwork
    override fun capabilities(network: Network) = manager.getNetworkCapabilities(network)
    override fun linkProperties(network: Network) = manager.getLinkProperties(network)
}

private fun Context.connectivity(): Connectivity? =
    getSystemService(ConnectivityManager::class.java)?.let(::SystemConnectivity)

/** A tunnel's own verdict says nothing of the network under it, so an active VPN answers unknown. */
fun Context.activeReachability(): Reachability = activeReachability(connectivity())

internal fun activeReachability(connectivity: Connectivity?): Reachability {
    val source = connectivity ?: return Reachability.UNKNOWN
    val network = source.activeNetwork ?: return Reachability.UNVALIDATED
    val capabilities = source.capabilities(network) ?: return Reachability.UNKNOWN
    if (capabilities.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) return Reachability.UNKNOWN
    return capabilities.reachability()
}

fun linkMtu(properties: LinkProperties): Int = linkMtuOf(properties, Build.VERSION.SDK_INT, ::systemInterfaceMtu)

// The caller passes SDK_INT, which lint cannot follow through the parameter.
@SuppressLint("NewApi")
internal fun linkMtuOf(properties: LinkProperties, sdk: Int, interfaceMtu: (String) -> Int): Int {
    if (sdk >= Build.VERSION_CODES.Q && properties.mtu > 0) return properties.mtu
    val name = properties.interfaceName ?: return 0
    return interfaceMtu(name)
}

private fun systemInterfaceMtu(name: String): Int =
    try {
        NetworkInterface.getByName(name)?.mtu ?: 0
    } catch (e: SocketException) {
        Log.w("NetworkFacts", "The MTU of an interface is unreadable: $e")
        0
    }

fun Context.networkMtu(network: Network): Int =
    connectivity()?.linkProperties(network)?.let(::linkMtu) ?: 0

/** Zero under a tunnel: the question is about the link it would stand on. */
fun Context.activeMtuUnlessVpn(): Int = activeMtuUnlessVpn(connectivity(), ::linkMtu)

internal fun activeMtuUnlessVpn(connectivity: Connectivity?, mtuOf: (LinkProperties) -> Int): Int {
    val source = connectivity ?: return 0
    val network = source.activeNetwork ?: return 0
    val capabilities = source.capabilities(network) ?: return 0
    if (capabilities.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) return 0
    return source.linkProperties(network)?.let(mtuOf) ?: 0
}

/** Null unless the active network is a VPN with a known interface. */
fun Context.tunnelInterfaceName(): String? = tunnelInterfaceName(connectivity())

internal fun tunnelInterfaceName(connectivity: Connectivity?): String? {
    val source = connectivity ?: return null
    val network = source.activeNetwork ?: return null
    val capabilities = source.capabilities(network) ?: return null
    if (!capabilities.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) return null
    return source.linkProperties(network)?.interfaceName
}

/** [carriesIpv4] null means not known: the order the system returned stands. */
fun chooseServerAddress(addresses: List<InetAddress>, carriesIpv4: Boolean?): InetAddress {
    require(addresses.isNotEmpty()) { "No addresses to choose from" }
    return when (carriesIpv4) {
        null -> addresses.first()
        true -> addresses.firstOrNull { it is Inet4Address } ?: addresses.first()
        false -> addresses.firstOrNull { it !is Inet4Address } ?: addresses.first()
    }
}

/** Null when the network has gone and its link is unknown. */
fun Context.carriesIpv4(network: Network): Boolean? =
    connectivity()?.linkProperties(network)?.let { carriesIpv4(it, Build.VERSION.SDK_INT) }

// The caller passes SDK_INT, which lint cannot follow through the parameter.
@SuppressLint("NewApi")
internal fun carriesIpv4(properties: LinkProperties, sdk: Int): Boolean =
    properties.linkAddresses.any { it.address is Inet4Address } ||
        (sdk >= Build.VERSION_CODES.R && properties.nat64Prefix != null)
