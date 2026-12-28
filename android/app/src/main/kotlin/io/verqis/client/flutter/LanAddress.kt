package io.verqis.client.flutter

import io.verqis.client.util.Log
import java.net.Inet4Address
import java.net.InetAddress
import java.net.NetworkInterface
import java.net.SocketException

private const val TAG = "LanAddress"

/**
 * Where a neighbour finds the phone, in this order: Wi-Fi, its own hotspot, Ethernet, USB tethering, each by
 * the transport the desktop service names. USB tethering is a cable to the neighbour. A mobile network's
 * private address is the carrier's, and the hotspot is no network `ConnectivityManager` lists.
 */
private val NEIGHBOUR_INTERFACES = listOf(
    "wlan" to "wifi",
    "swlan" to "wifi",
    "ap" to "wifi",
    "eth" to "ethernet",
    "rndis" to "ethernet",
)

internal data class NeighbourAddress(val address: String, val transport: String)

/** The phone's address on each local network it shares with others, the likeliest first. */
internal fun lanAddresses(): List<NeighbourAddress> {
    val adapters = try {
        NetworkInterface.getNetworkInterfaces()?.toList().orEmpty().filter(NetworkInterface::isUp)
    } catch (e: SocketException) {
        Log.w(TAG, "The interfaces could not be listed: $e")
        return emptyList()
    }
    return lanAddressesAmong(adapters.map { it.name to it.inetAddresses.toList() })
}

internal fun lanAddressesAmong(adapters: List<Pair<String, List<InetAddress>>>): List<NeighbourAddress> =
    adapters
        .mapNotNull { adapter ->
            NEIGHBOUR_INTERFACES.indexOfFirst { adapter.first.startsWith(it.first) }.takeIf { it >= 0 }?.let { it to adapter }
        }
        .sortedBy { it.first }
        .mapNotNull { (kind, adapter) ->
            adapter.second.firstOrNull { it is Inet4Address && it.isSiteLocalAddress }?.hostAddress
                ?.let { NeighbourAddress(it, NEIGHBOUR_INTERFACES[kind].second) }
        }
