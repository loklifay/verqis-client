package io.verqis.client.awg

import io.verqis.client.util.AddressFamily
import io.verqis.client.util.Subnet
import io.verqis.client.util.canonicalText
import java.net.InetAddress
import java.nio.ByteBuffer

/**
 * The size to give the interface, or 0 to leave it at [ceiling]. [measure] asks every target at
 * once and is null when none answered, a measurement called off by [stopped] returns 0.
 * When no target answers at any size, [fallback] (a size safe everywhere) is returned.
 */
internal fun narrowerPathMtu(
    targets: List<String>,
    ceiling: Int,
    fallback: Int,
    stopped: () -> Boolean,
    measure: (List<String>) -> Int?
): Int {
    if (stopped()) return 0
    val measured = if (targets.isEmpty()) null else measure(targets)
    if (stopped()) return 0
    if (measured != null) return if (measured in 1 until ceiling) measured else 0
    return if (fallback in 1 until ceiling) fallback else 0
}

/**
 * Where the far end of the tunnel usually sits, without the client's own address. A lone /32 names no
 * network, so its /24 is assumed: our installs take the network address, others the first host.
 */
internal fun tunnelPeerGuesses(addresses: List<Subnet>): List<String> {
    val own = addresses.firstOrNull { it.family == AddressFamily.IPV4 } ?: return emptyList()
    if (own.prefix == 0) return emptyList()
    val value = ByteBuffer.wrap(own.address.address).int
    val guesses = when (own.prefix) {
        32 -> (value and -0x100).let { network -> listOf(network, network + 1) }
        31 -> listOf(value xor 1)
        else -> listOf((value and (-1 shl (32 - own.prefix))) + 1)
    }
    return (guesses - value).map { guess ->
        InetAddress.getByAddress(ByteBuffer.allocate(4).putInt(guess).array()).canonicalText()
    }
}
