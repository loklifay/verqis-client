package io.verqis.client.protocol

import io.verqis.client.util.AddressRange
import io.verqis.client.util.Subnet
import io.verqis.client.util.narrowedTo
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

internal const val BYPASS_LOCAL_NETWORK = "bypassLocalNetwork"
internal const val LOCAL_NETWORKS = "localNetworks"
internal const val CONNECTED_LOCAL_NETWORKS = "connectedLocalNetworks"
internal const val LOCAL_NETWORK_ROUTES = "localNetworkRoutes"

/** Only a JSON `true` turns the bypass on, any other value leaves the other keys unread. */
internal fun bypassesLocalNetwork(config: JSONObject): Boolean = config.opt(BYPASS_LOCAL_NETWORK) == true

/** The subnet with its host bits cleared, the form the system and the comparisons take. */
internal val Subnet.masked: Subnet get() = Subnet.of(AddressRange.of(this).first, prefix)

/**
 * The part of the local network bypass that follows the network under the tunnel: [candidates] leave
 * it only as far as that network holds them, [gateways] on any network, as Android cannot pick the
 * adapter beside a gateway. Neither is in a static list: it would leave through the default gateway.
 */
class FollowedNetworks private constructor(val candidates: List<Subnet>, val gateways: List<Subnet>) {

    /** What the interface leaves outside the tunnel on [subnets], the masked networks under the tunnel. */
    fun keptOut(subnets: Collection<Subnet>): Set<Subnet> = narrowedTo(candidates, connected(subnets))

    /** The subnets under the tunnel in their order, then the networks behind gateways, first occurrence wins. */
    fun connected(subnets: Collection<Subnet>): List<Subnet> =
        (subnets.map { it.masked } + gateways.map { it.masked }).distinct()

    companion object {
        /** Null when the config follows nothing. */
        fun of(config: JSONObject): FollowedNetworks? {
            if (!bypassesLocalNetwork(config)) return null
            val gateways = gatewayNetworks(config.optJSONArray(LOCAL_NETWORK_ROUTES))
            val listed = config.optJSONArray(LOCAL_NETWORKS).subnets(LOCAL_NETWORKS).mapTo(hashSetOf()) { it.masked }
            val candidates = config.optJSONArray(CONNECTED_LOCAL_NETWORKS).subnets(CONNECTED_LOCAL_NETWORKS) +
                gateways.filter { it.masked in listed }
            if (candidates.isEmpty() && gateways.isEmpty()) return null
            return FollowedNetworks(candidates, gateways)
        }

        /** The gateway itself is not read: Android cannot route through one. */
        private fun gatewayNetworks(routes: JSONArray?): List<Subnet> {
            if (routes == null) return emptyList()
            return (0 until routes.length()).mapNotNull { index ->
                val network = (routes.opt(index) as? JSONObject)?.opt("network") as? String
                network?.takeIf { it.isNotBlank() }?.let { parsedField(LOCAL_NETWORK_ROUTES) { Subnet.parse(it) } }
            }
        }
    }
}

/** Every entry must be a string, an empty one is as unreadable as any other bad one. */
internal fun JSONArray?.subnets(field: String): List<Subnet> =
    strings(field).map { parsedField(field) { Subnet.parse(it) } }

/** No array is no entries. A JSON error rather than a coerced value: `getString` would turn 42 into "42". */
fun JSONArray?.strings(field: String): List<String> {
    if (this == null) return emptyList()
    return (0 until length()).map { index ->
        opt(index) as? String ?: throw JSONException("An entry of $field is not a string")
    }
}
