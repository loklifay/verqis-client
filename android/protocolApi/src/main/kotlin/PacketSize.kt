package io.verqis.client.protocol

/**
 * What `awg-quick` gives a server's interface over a 1500 link when its config names no size: a
 * wider packet does not reach the device.
 */
const val SERVER_INTERFACE_MTU = 1420

/** The least a link that carries IPv6 may have. */
const val IPV6_MINIMUM_MTU = 1280

/** The least any IPv4 host must accept. */
const val IPV4_MINIMUM_MTU = 576

/** Taken where the link's size is not known. */
const val UNKNOWN_LINK_MTU = IPV6_MINIMUM_MTU

/** The interface's size over a link of [linkMtu] when each packet costs [packetCost] bytes. */
fun estimatedMtu(linkMtu: Int, packetCost: Int, carriesIpv6: Boolean): Int =
    maxOf(minOf(linkMtu - packetCost, SERVER_INTERFACE_MTU), if (carriesIpv6) IPV6_MINIMUM_MTU else IPV4_MINIMUM_MTU)
