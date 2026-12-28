package io.verqis.client.xray

import io.verqis.client.protocol.InterfaceSpec
import io.verqis.client.protocol.ProxyProfile
import io.verqis.client.protocol.appsFrom
import io.verqis.client.protocol.resolversFrom
import io.verqis.client.protocol.sitesFrom
import io.verqis.client.util.Subnet
import io.verqis.client.wireguard.optionalInt
import org.json.JSONException
import org.json.JSONObject

/** Diagnostics find the core's sockets in `/proc/net/tcp` by this address. */
internal const val INTERFACE_ADDRESS = "10.0.42.2/30"

/** Paired with the desktop service's 1376: the two change together. */
internal const val DEFAULT_MTU = 1500

internal const val CORE_MEMORY = 52_428_800L

/** The documents a core restart takes whole, as rules. */
internal val DOCUMENT_KEYS = listOf("xray_config_data", "ssxray_config_data")

private val ALL_IPV4 = Subnet.parse("0.0.0.0/0")
private val GLOBAL_IPV6 = Subnet.parse("2000::/3")

private fun dataOf(config: JSONObject): JSONObject? = DOCUMENT_KEYS.firstNotNullOfOrNull { config.optJSONObject(it) }

/** The tags Dart names beside the document, empty for a session it kept before it did. */
internal fun tunnelOutboundsOf(config: JSONObject): List<String> {
    val named = dataOf(config)?.optJSONArray("tunnelOutbounds") ?: return emptyList()
    return (0 until named.length()).map { named.optString(it) }
}

/** The core's document from `xray_config_data`, else `ssxray_config_data`, cleaned for [inbound]. */
internal fun coreDocumentOf(config: JSONObject, inbound: CoreInbound): JSONObject {
    val data = dataOf(config) ?: throw JSONException("The config carries no XRay document")
    val text = data.get("config") as? String ?: throw JSONException("The XRay document is not a string")
    return JSONObject(text).also { XrayDocument.sanitize(it, inbound) }
}

internal fun ProxyProfile.inbound(): CoreInbound = LocalInbound(host, port, user, password)

/** The interface the core reads: one address, the whole IPv4 internet, IPv6 by [ipv6Mode], and the session's lists. */
internal fun interfaceSpecOf(config: JSONObject, ownPackage: String): InterfaceSpec {
    val mtu = config.optionalInt("mtu") ?: DEFAULT_MTU
    return InterfaceSpec.Builder(blocking = false, mtu = mtu)
        .addAddress(Subnet.parse(INTERFACE_ADDRESS))
        .resolversFrom(config)
        .includeRoute(ALL_IPV4)
        .apply {
            when (config.optString("ipv6Mode")) {
                "tunnel" -> includeRoute(GLOBAL_IPV6)
                "bypass" -> allowBothFamilies = true
            }
        }
        .sitesFrom(config, sitesForbidden = false)
        .appsFrom(config, ownPackage)
        .build()
}

/** What the core reports of its key exchange, as the codes Dart and the desktop service read. */
internal fun postQuantumCode(keyShare: Int): Int = when (keyShare) {
    1 -> 4
    2 -> 5
    else -> 0
}
