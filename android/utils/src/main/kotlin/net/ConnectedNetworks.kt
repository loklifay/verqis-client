package io.verqis.client.util

import java.net.InetAddress

/**
 * The networks [addresses] stand on, each masked to its on-link length, as netkit's
 * `localnet.Subnets` reads them: loopback, link-local, multicast and a zero length say nothing
 * about which network a host is on.
 */
fun connectedSubnets(addresses: Collection<Subnet>): Set<Subnet> =
    addresses.filter { network ->
        val address = network.address
        network.prefix > 0 && !address.isAnyLocalAddress && !address.isLoopbackAddress &&
            !address.isLinkLocalAddress && !address.isMulticastAddress
    }.mapTo(linkedSetOf(), Subnet::masked)

/** The part of [candidates] inside [connected], as netkit's `localnet.Narrow`. */
fun narrowedTo(candidates: Collection<Subnet>, connected: Collection<Subnet>): Set<Subnet> {
    val narrowed = linkedSetOf<Subnet>()
    val networks = connected.map(Subnet::masked)
    for (candidate in candidates.map(Subnet::masked)) {
        for (subnet in networks) {
            if (candidate.family != subnet.family) continue
            when {
                candidate.prefix <= subnet.prefix && candidate.holds(subnet.address) -> narrowed += subnet
                subnet.prefix <= candidate.prefix && subnet.holds(candidate.address) -> narrowed += candidate
            }
        }
    }
    return narrowed
}

private val Subnet.masked: Subnet
    get() = Subnet.of(networkAddressOf(address, prefix), prefix)

/** The receiver is [masked] already. */
private fun Subnet.holds(other: InetAddress): Boolean = networkAddressOf(other, prefix) == address
