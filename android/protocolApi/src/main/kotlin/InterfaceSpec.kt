package io.verqis.client.protocol

import android.os.Build
import io.verqis.client.util.AddressFamily
import io.verqis.client.util.RouteStep
import io.verqis.client.util.Subnet
import io.verqis.client.util.coveringSubnets
import java.net.InetAddress

/** WireGuard over UDP over IPv6 without additions, the largest ordinary kind. */
const val DEFAULT_PACKET_COST = 80

internal val ALL_IPV4: Subnet = Subnet.parse("0.0.0.0/0")
internal val ALL_IPV6: Subnet = Subnet.parse("::/0")

/** Of IPv6 only global unicast is routed: a default IPv6 route breaks connections on the local network. */
internal val GLOBAL_IPV6: Subnet = Subnet.parse("2000::/3")

private val IPV6_LOOPBACK: Subnet = Subnet.parse("::1/128")

/**
 * What the system's VPN builder needs, read from a session config and fixed once built. Routes are
 * normalized to what the system takes, subnets keep the host bits they were written with. An
 * engine extends it with its own data through the copying constructor.
 */
open class InterfaceSpec private constructor(
    val addresses: List<Subnet>,
    val resolvers: List<InetAddress>,
    val routes: List<RouteStep>,
    val includedApps: Set<String>,
    val excludedApps: Set<String>,
    val blockedApps: Set<String>,
    /** Of [blockedApps], those kept off one kind of network only. */
    val blockedOn: Map<String, BlockedOn>,
    /** The moment after which an installed app is blocked too, null under an include list, which has no room for it. */
    val newAppsSince: Long?,
    val allowBothFamilies: Boolean,
    val blocking: Boolean,
    /** Zero chooses the size automatically. */
    val mtu: Int,
    val followed: FollowedNetworks?,
    /** Whether the routes leave the [followed] networks out, rather than the classifier's rules. */
    val routesDecideFollowed: Boolean,
    val packetCost: Int
) {
    protected constructor(base: InterfaceSpec) : this(
        base.addresses, base.resolvers, base.routes, base.includedApps, base.excludedApps, base.blockedApps,
        base.blockedOn, base.newAppsSince, base.allowBothFamilies, base.blocking, base.mtu, base.followed, base.routesDecideFollowed, base.packetCost
    )

    val blocked: BlockedApps get() = BlockedApps(blockedApps, blockedOn, newAppsSince)

    val hasIpv6Address: Boolean get() = addresses.any { it.family == AddressFamily.IPV6 }

    /** Whether [other] builds the interface this one built, so a session may keep it. */
    fun buildsSameInterface(other: InterfaceSpec): Boolean =
        addresses == other.addresses && resolvers == other.resolvers && routes == other.routes &&
            includedApps == other.includedApps && excludedApps == other.excludedApps &&
            blockedApps == other.blockedApps && blockedOn == other.blockedOn && newAppsSince == other.newAppsSince &&
            allowBothFamilies == other.allowBothFamilies && blocking == other.blocking && mtu == other.mtu &&
            followed?.candidates == other.followed?.candidates && followed?.gateways == other.followed?.gateways &&
            routesDecideFollowed == other.routesDecideFollowed && packetCost == other.packetCost

    /**
     * Collects a spec and checks it on [build]. [blocking] and [mtu] are the engine's defaults: the
     * AmneziaWG router blocks and sizes automatically, XRay does neither.
     */
    class Builder(private val blocking: Boolean, var mtu: Int) {
        private val addresses = mutableListOf<Subnet>()
        private val resolvers = mutableListOf<InetAddress>()
        private val routes = mutableListOf<RouteStep>()
        private val includedSites = mutableListOf<Subnet>()
        private val excludedSites = mutableListOf<Subnet>()
        private val includedApps = linkedSetOf<String>()
        private val excludedApps = linkedSetOf<String>()
        private val blockedApps = linkedSetOf<String>()
        private val blockedOn = mutableMapOf<String, BlockedOn>()
        private var newAppsSince: Long? = null
        private var ownApp: String? = null
        private var followed: FollowedNetworks? = null
        private var routesDecideFollowed = false

        var allowBothFamilies = false
        var packetCost = DEFAULT_PACKET_COST

        fun addAddress(subnet: Subnet) = apply { addresses += subnet }

        fun addResolver(address: InetAddress) = apply { resolvers += address }

        fun includeRoute(subnet: Subnet) = apply { routes += RouteStep(subnet, include = true) }

        fun excludeRoute(subnet: Subnet) = apply { routes += RouteStep(subnet, include = false) }

        /** Only these sites go through the tunnel. */
        fun includeSite(subnet: Subnet) = apply { includedSites += subnet }

        /** Every site goes through the tunnel but these. */
        fun excludeSite(subnet: Subnet) = apply { excludedSites += subnet }

        fun includeApp(packageName: String) = apply { includedApps += packageName }

        fun excludeApp(packageName: String) = apply { excludedApps += packageName }

        /** A null [on] blocks it on every network. */
        fun blockApp(packageName: String, on: BlockedOn? = null) = apply {
            blockedApps += packageName
            if (on != null) blockedOn[packageName] = on else blockedOn -= packageName
        }

        fun blockAppsInstalledAfter(moment: Long) = apply { newAppsSince = moment }

        /** The client's own requests, subscriptions and probes, go through the session whatever the lists say. */
        fun keepInTunnel(ownPackage: String) = apply { ownApp = ownPackage }

        fun follow(networks: FollowedNetworks, routesDecide: Boolean) = apply {
            followed = networks
            routesDecideFollowed = routesDecide
        }

        /** Throws [BadConfigException] naming every problem at once. */
        fun build(): InterfaceSpec {
            val problems = mutableListOf<String>()
            if (includedSites.isNotEmpty() && excludedSites.isNotEmpty()) {
                problems += "both an include and an exclude list of sites"
            }
            val normalized = if (problems.isEmpty()) normalizedRoutes() else routes.toList()
            if (addresses.isEmpty()) problems += "no interface address"
            if (normalized.isEmpty()) problems += "no route"
            if (mtu < 0) problems += "a negative MTU"
            if (problems.isNotEmpty()) throw BadConfigException("The interface has ${problems.joinToString()}")

            val own = ownApp
            val blocked = blockedApps - setOfNotNull(own)
            val excluded = excludedApps - setOfNotNull(own) - blocked
            val included = if (includedApps.isEmpty()) includedApps.toSet() else includedApps + blocked + setOfNotNull(own)
            return InterfaceSpec(
                addresses.toList(), resolvers.toList(), normalized, included, excluded, blocked,
                blockedOn.filterKeys { it in blocked }, newAppsSince.takeIf { includedApps.isEmpty() }, allowBothFamilies, blocking, mtu, followed, routesDecideFollowed, packetCost
            )
        }

        private fun normalizedRoutes(): List<RouteStep> {
            var steps = routes.toList()
            if (includedSites.isNotEmpty()) {
                val defaults = setOf(ALL_IPV4, ALL_IPV6, GLOBAL_IPV6)
                steps = steps.filterNot { it.include && it.subnet in defaults } +
                    includedSites.map { RouteStep(it, include = true) }
            }
            if (excludedSites.isNotEmpty()) {
                steps = steps + RouteStep(ALL_IPV4, include = true) + RouteStep(GLOBAL_IPV6, include = true) +
                    excludedSites.map { RouteStep(it, include = false) }
            }
            steps = steps.map { if (it.include && it.subnet == ALL_IPV6) RouteStep(GLOBAL_IPV6, include = true) else it }
            if (!canExcludeRoutes() && steps.any { !it.include }) {
                steps = coveringSubnets(steps).map { RouteStep(it, include = true) }
            }
            return steps.filterNot { it.include && it.subnet.isLoopback() }.distinct()
        }
    }
}

internal fun canExcludeRoutes(): Boolean = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU

/** Loopback is never led into the tunnel: any IPv4 route starting at 127, and `::1/128`. */
private fun Subnet.isLoopback(): Boolean = when (family) {
    AddressFamily.IPV4 -> address.address[0].toInt() == 127
    AddressFamily.IPV6 -> this == IPV6_LOOPBACK
}
