package io.verqis.client.protocol

import io.verqis.client.util.AddressFamily
import io.verqis.client.util.Log
import io.verqis.client.util.Subnet
import io.verqis.client.util.parseAddress
import org.json.JSONObject

private const val TAG = "SessionConfig"

private const val SPLIT_OFF = 0
private const val SPLIT_ONLY = 1
private const val SPLIT_EXCEPT = 2

private val LIMITED_BROADCAST = parseAddress("255.255.255.255")

/** The rule kind of the classifier that matches the connected networks. */
private const val CONNECTED_RULE_KIND = "connected"

/*
 * The steps every engine shares to read a session config into an [InterfaceSpec.Builder]. Each
 * reads the whole session config, never an engine's own data, and each can be called alone.
 */

/** `dns1` and `dns2`, trimmed, empty is unset. Literals only: a name here is a bad config, not a lookup. */
fun InterfaceSpec.Builder.resolversFrom(config: JSONObject) = apply {
    for (field in listOf("dns1", "dns2")) {
        val text = config.optString(field).trim()
        if (text.isNotEmpty()) addResolver(parsedField(field) { parseAddress(text) })
    }
}

fun InterfaceSpec.Builder.globalRoutes() = apply {
    includeRoute(ALL_IPV4)
    includeRoute(GLOBAL_IPV6)
}

/**
 * The site lists, unless the engine's own routes already split the traffic ([sitesForbidden]).
 * The local network's multicast and broadcast leave the tunnel either way.
 */
fun InterfaceSpec.Builder.sitesFrom(config: JSONObject, sitesForbidden: Boolean) = apply {
    if (sitesForbidden) {
        Log.i(TAG, "The engine's own routes split the traffic, so the site lists are not applied")
    } else {
        when (splitType(config, "splitTunnelType")) {
            SPLIT_ONLY -> sites(config).forEach(::includeSite)
            SPLIT_EXCEPT -> sites(config).forEach(::excludeSite)
        }
    }
    localBroadcast(config).forEach(::excludeRoute)
}

/**
 * The followed local networks, and whether the interface's routes leave them out: only an exclude
 * list of sites has room for them, and a rule on connected networks hands them to the classifier.
 */
fun InterfaceSpec.Builder.followedNetworksFrom(config: JSONObject, sitesForbidden: Boolean) = apply {
    val networks = FollowedNetworks.of(config) ?: return@apply
    val routesDecide = !sitesForbidden && splitType(config, "splitTunnelType") == SPLIT_EXCEPT &&
        !hasConnectedRule(config)
    follow(networks, routesDecide)
}

/**
 * The app lists, read whole before anything is applied, so a bad config leaves the builder as it
 * was. Needs no engine: the holding interface uses it with its own package.
 */
fun InterfaceSpec.Builder.appsFrom(config: JSONObject, ownPackage: String) = apply {
    val blocked = config.optJSONArray("blockedApps").strings("blockedApps")
    val on = blockedOn(config, blocked)
    val type = splitType(config, "appSplitTunnelType")
    val listed = if (type == SPLIT_OFF) emptyList() else config.getJSONArray("splitTunnelApps").strings("splitTunnelApps")
    keepInTunnel(ownPackage)
    blocked.forEach { blockApp(it, on[it]) }
    config.optLong(BlockedApps.NEW_SINCE_KEY).takeIf { it > 0 }?.let(::blockAppsInstalledAfter)
    when (type) {
        SPLIT_ONLY -> listed.forEach(::includeApp)
        SPLIT_EXCEPT -> listed.forEach(::excludeApp)
    }
}

/** `blockedAppsOn`: a blocked app's one kind of network, an app it does not name is blocked on every one. */
private fun blockedOn(config: JSONObject, blocked: List<String>): Map<String, BlockedOn> {
    val entries = config.optJSONObject("blockedAppsOn") ?: return emptyMap()
    return blocked.mapNotNull { app ->
        val wire = entries.optString(app).ifEmpty { return@mapNotNull null }
        app to (BlockedOn.ofWire(wire) ?: throw BadConfigException("The config field blockedAppsOn holds an unknown network"))
    }.toMap()
}

/** The encrypted resolvers to look the server's name up with, in order, empty takes the built-in ones. */
fun serverResolvers(config: JSONObject): List<String> {
    val entries = config.optJSONArray("serverResolvers") ?: return emptyList()
    return (0 until entries.length()).mapNotNull { index -> (entries.opt(index) as? String)?.takeIf { it.isNotBlank() } }
}

/** A comma-separated list of subnets, as `client_ip` holds them, each entry trimmed. */
fun commaSeparatedSubnets(field: String, text: String): List<Subnet> = subnetEntries(field, text.split(','))

/** Each entry trimmed, as `allowed_ips` holds them. */
fun subnetEntries(field: String, entries: List<String>): List<Subnet> =
    entries.map { entry -> parsedField(field) { Subnet.parse(entry.trim()) } }

private fun splitType(config: JSONObject, field: String): Int {
    val type = if (config.isNull(field)) SPLIT_OFF else config.getInt(field)
    if (type !in SPLIT_OFF..SPLIT_EXCEPT) throw BadConfigException("The config field $field holds an unknown mode")
    return type
}

/** Required once a list is asked for: its absence is a JSON error. */
private fun sites(config: JSONObject): List<Subnet> =
    config.getJSONArray("splitTunnelSites").subnets("splitTunnelSites")

/**
 * Multicast and limited broadcast stay on the network, so an app joins a group there and answers
 * from its own port as it would without a tunnel. IPv6 multicast never enters the tunnel anyway.
 */
private fun localBroadcast(config: JSONObject): List<Subnet> {
    if (!bypassesLocalNetwork(config)) return emptyList()
    return config.optJSONArray(LOCAL_NETWORKS).subnets(LOCAL_NETWORKS).filter {
        it.family == AddressFamily.IPV4 && (it.address.isMulticastAddress || it.address == LIMITED_BROADCAST)
    }
}

private fun hasConnectedRule(config: JSONObject): Boolean {
    val rules = config.optJSONArray("domainRules") ?: return false
    return (0 until rules.length()).any { rules.optJSONObject(it)?.optString("kind") == CONNECTED_RULE_KIND }
}
