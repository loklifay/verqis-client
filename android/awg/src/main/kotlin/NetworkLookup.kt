package io.verqis.client.awg

import io.verqis.client.protocol.RESOLVER_PROBE_TIMEOUT_MS
import io.verqis.client.protocol.SERVER_LOOKUP_TIMEOUT_MS
import java.net.InetAddress
import io.verqis.client.engines.awgrouter.Awgrouter
import io.verqis.client.engines.awgrouter.Protector
import io.verqis.client.util.LinkFamilies

/**
 * What the network's own resolver at [resolver] says about [name], from a socket [protect] keeps
 * out of the tunnel, as the JSON of one resolver's side. An empty [resolver] is a network that named none. Blocks.
 */
fun lookupPastTunnel(name: String, resolver: String, protect: (Int) -> Boolean): String =
    Awgrouter.lookupPastTunnel(
        name,
        resolver,
        RESOLVER_PROBE_TIMEOUT_MS,
        Protector { descriptor -> protect(descriptor) }
    )

/**
 * What encrypted resolvers answer for [host]: [upstreams] first, then the built-in ones, from
 * sockets [protect] keeps out of the tunnel. An address of a family [families] says the network does
 * not reach is no answer, null knows neither. Throws when none answered. Blocks.
 */
fun lookupServerEncrypted(
    host: String,
    upstreams: List<String>,
    families: LinkFamilies? = null,
    protect: (Int) -> Boolean
): List<InetAddress> =
    Awgrouter.resolveServer(
        host,
        upstreams.joinToString("\n"),
        families?.ipv4 ?: false,
        families?.ipv6 ?: false,
        SERVER_LOOKUP_TIMEOUT_MS,
        Protector { descriptor -> protect(descriptor) }
    ).lines().dropLast(1).map { InetAddress.getByName(it) }
