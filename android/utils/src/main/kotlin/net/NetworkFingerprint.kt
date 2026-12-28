package io.verqis.client.util

import android.content.Context
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import androidx.core.content.getSystemService
import java.net.Inet4Address
import java.net.InetAddress
import org.json.JSONObject

enum class NetworkTransport { WIFI, ETHERNET, CELLULAR, OTHER }

/**
 * Built from [LinkProperties], which needs no permission, unlike the SSID, which is only a
 * caption over it. Cellular has no local subnet, so both halves are null there.
 */
data class NetworkFingerprint(
    val transport: NetworkTransport,
    val subnet: String?,
    val gateway: String?
)

/** As the client writes one, `{transport, subnet, gateway}`, null for a transport it does not name. */
fun fingerprintOfEntry(entry: JSONObject): NetworkFingerprint? {
    val transport = runCatching {
        NetworkTransport.valueOf(entry.optString("transport").uppercase())
    }.getOrNull() ?: return null
    return NetworkFingerprint(
        transport,
        entry.optString("subnet").ifBlank { null },
        entry.optString("gateway").ifBlank { null }
    )
}

/** Null for a VPN: the tunnel over a network is never the network to trust. */
fun fingerprintOf(connectivityManager: ConnectivityManager, network: Network): NetworkFingerprint? {
    val capabilities = connectivityManager.getNetworkCapabilities(network) ?: return null
    return fingerprintOf(capabilities, connectivityManager.getLinkProperties(network))
}

fun fingerprintOf(capabilities: NetworkCapabilities, link: LinkProperties?): NetworkFingerprint? {
    if (capabilities.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) return null
    val transport = transportOf(capabilities)
    if (transport == NetworkTransport.CELLULAR) {
        return NetworkFingerprint(transport, null, null)
    }
    if (link == null) return null
    return fingerprintOf(
        transport,
        link.linkAddresses.map { Subnet.of(it.address, it.prefixLength) },
        defaultGatewaysOf(link)
    )
}

/**
 * The interface's own address is left out: a new DHCP lease in the same network changes it. The
 * gateway is the one of the subnet's family, wherever among [gateways] it stands.
 */
fun fingerprintOf(
    transport: NetworkTransport,
    addresses: List<Subnet>,
    gateways: List<InetAddress>
): NetworkFingerprint? {
    val address = addresses.firstOrNull { it.family == AddressFamily.IPV4 && !it.address.isLoopbackAddress }
        ?: addresses.firstOrNull { !it.address.isLoopbackAddress && !it.address.isLinkLocalAddress }
        ?: return null
    val subnet = Subnet.of(networkAddressOf(address.address, address.prefix), address.prefix)
    val gateway = gateways.firstOrNull { (it is Inet4Address) == (address.family == AddressFamily.IPV4) && !it.isAnyLocalAddress }
    return NetworkFingerprint(transport, subnet.toString(), gateway?.canonicalText())
}

/** Null under a tunnel, where the service reads the fingerprint off the watched network. */
fun activeNetworkFingerprint(context: Context): NetworkFingerprint? {
    val connectivityManager = context.getSystemService<ConnectivityManager>() ?: return null
    val active = connectivityManager.activeNetwork ?: return null
    return fingerprintOf(connectivityManager, active)
}

fun transportOf(capabilities: NetworkCapabilities): NetworkTransport = when {
    capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> NetworkTransport.WIFI
    capabilities.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> NetworkTransport.ETHERNET
    capabilities.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> NetworkTransport.CELLULAR
    else -> NetworkTransport.OTHER
}

/** An on-link default route carries `0.0.0.0`, which identifies nothing. */
internal fun defaultGatewaysOf(link: LinkProperties): List<InetAddress> = link.routes
    .filter { it.isDefaultRoute }
    .mapNotNull { route -> route.gateway?.takeUnless { it.isAnyLocalAddress } }

internal fun networkAddressOf(address: InetAddress, prefixLength: Int): InetAddress {
    val bytes = address.address
    for (index in bytes.indices) {
        val kept = (prefixLength - index * 8).coerceIn(0, 8)
        val mask = if (kept == 0) 0 else (0xff shl (8 - kept)) and 0xff
        bytes[index] = (bytes[index].toInt() and mask).toByte()
    }
    return InetAddress.getByAddress(bytes)
}
