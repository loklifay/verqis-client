package io.verqis.client.awg

import io.verqis.client.protocol.InterfaceSpec
import io.verqis.client.util.AddressFamily
import io.verqis.client.util.canonicalText
import io.verqis.client.util.parseAddress
import java.net.InetAddress

/**
 * RFC 2544 measurement space and a ULA, routed nowhere. The interface routes them into itself
 * and the router answers before anything else decides.
 */
internal const val RESOLVER_V4 = "198.18.0.53"
internal const val RESOLVER_V6 = "fd00:198:18::53"

/** Where the session answers names itself, empty leaves the resolvers of the config. */
internal fun resolverAddressesFor(config: InterfaceSpec, policy: RouterPolicy): List<InetAddress> {
    if (!policy.needsResolver) return emptyList()
    // A resolver with nowhere to forward would be the interface's only one and answer nothing.
    if (config.resolvers.isEmpty()) return emptyList()

    return resolverAddresses(
        carriesIpv4 = config.addresses.any { it.family == AddressFamily.IPV4 },
        carriesIpv6 = config.addresses.any { it.family == AddressFamily.IPV6 }
    )
}

internal fun Collection<InetAddress>.wireList(): String = joinToString(",") { it.canonicalText() }

/** A query from an address the tunnel does not own is routed back to nobody. */
internal fun resolverAddresses(carriesIpv4: Boolean, carriesIpv6: Boolean): List<InetAddress> =
    buildList {
        if (carriesIpv4) add(parseAddress(RESOLVER_V4))
        if (carriesIpv6) add(parseAddress(RESOLVER_V6))
    }
