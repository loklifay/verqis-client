package io.verqis.client.flutter

import android.os.Bundle
import io.verqis.client.protocol.TunnelState
import io.verqis.client.service.ChannelKeys
import io.verqis.client.util.Reachability
import org.json.JSONObject

internal const val STATUS_STATE = "state"
internal const val STATUS_CONNECTED_FOR = "connectedForMillis"
internal const val STATUS_PAUSE_LEFT = "pauseLeftMillis"
internal const val STATUS_ALWAYS_ON = "alwaysOn"
internal const val STATUS_LOCKDOWN = "lockdown"
internal const val STATUS_NETWORK = "network"

private val SHARED_PREFIXES = listOf("0.0.0.0:", "[::]:")

/**
 * The status map Dart parses with the desktop service's parser. The first nine keys are always there,
 * in this order, the fixture `tunnel_status.json` pins it. Always-on and lockdown are left out where
 * nobody could read them, which is not «off».
 */
internal fun statusMap(
    status: Bundle,
    network: Reachability,
    neighbourAddresses: () -> List<NeighbourAddress> = ::lanAddresses
): LinkedHashMap<String, Any> {
    val map = linkedMapOf<String, Any>(
        STATUS_STATE to TunnelState.of(status).wire,
        STATUS_CONNECTED_FOR to status.getLong(ChannelKeys.CONNECTED_FOR),
        STATUS_PAUSE_LEFT to status.getLong(ChannelKeys.PAUSE_LEFT),
        "downByRule" to status.getBoolean(ChannelKeys.DOWN_BY_RULE),
        "downForPortal" to status.getBoolean(ChannelKeys.DOWN_FOR_PORTAL),
        "stopAsked" to status.getBoolean(ChannelKeys.STOP_ASKED),
        "unanswered" to status.getBoolean(ChannelKeys.UNANSWERED),
        "starved" to status.getBoolean(ChannelKeys.STARVED),
        "localNetworksBehind" to status.getBoolean(ChannelKeys.LOCAL_NETWORKS_BEHIND),
        "appsBehind" to status.getBoolean(ChannelKeys.APPS_BEHIND),
        STATUS_NETWORK to network.wireName,
    )
    if (status.containsKey(ChannelKeys.ALWAYS_ON)) map[STATUS_ALWAYS_ON] = status.getBoolean(ChannelKeys.ALWAYS_ON)
    if (status.containsKey(ChannelKeys.LOCKDOWN)) map[STATUS_LOCKDOWN] = status.getBoolean(ChannelKeys.LOCKDOWN)
    val listening = status.getString(ChannelKeys.PROXY_LISTENING).orEmpty()
    if (listening.isNotEmpty()) {
        val proxy = linkedMapOf<String, Any>(
            "listening" to listening,
            "shared" to SHARED_PREFIXES.any(listening::startsWith),
        )
        if (proxy["shared"] == true) proxy.putAll(neighbourFields(neighbourAddresses()))
        val clients = status.getInt(ChannelKeys.PROXY_CLIENTS, -1)
        if (clients >= 0) proxy["clients"] = clients
        guestsOf(status)?.let { proxy["guests"] = it }
        map["proxy"] = proxy
    }
    val digest = status.getString(ChannelKeys.CONFIG_DIGEST).orEmpty()
    if (digest.isNotEmpty()) map["configDigest"] = digest
    val serverId = status.getString(ChannelKeys.SESSION_SERVER_ID).orEmpty()
    if (serverId.isNotEmpty()) {
        val session = linkedMapOf<String, Any>("serverId" to serverId)
        fun named(key: String, value: String?) {
            if (!value.isNullOrEmpty()) session[key] = value
        }
        named("container", status.getString(ChannelKeys.SESSION_CONTAINER))
        named("variant", status.getString(ChannelKeys.SESSION_VARIANT))
        session["description"] = status.getString(ChannelKeys.SESSION_NAME).orEmpty()
        named("protocol", status.getString(ChannelKeys.SESSION_PROTOCOL))
        if (status.getBoolean(ChannelKeys.SESSION_NAME_IS_ADDRESS)) session["nameIsAddress"] = true
        named("ipv6", status.getString(ChannelKeys.SESSION_IPV6))
        resolverOf(status)?.let { session["resolver"] = it }
        val base = status.getString(ChannelKeys.SESSION_BASE_SERVER_ID).orEmpty()
        if (base.isNotEmpty()) session["baseServerId"] = base
        named("baseContainer", status.getString(ChannelKeys.SESSION_BASE_CONTAINER))
        if (status.getBoolean(ChannelKeys.SESSION_MOVED_BY_NETWORK)) session["movedByNetwork"] = true
        status.getString(ChannelKeys.SESSION_TERMS)?.takeIf { it.isNotEmpty() }?.let { session["terms"] = fieldsOf(JSONObject(it)) }
        map["session"] = session
    }
    val letThrough = status.getBundle(ChannelKeys.APPS_LET_THROUGH)
    if (letThrough != null && !letThrough.isEmpty) {
        map["appsLetThrough"] = letThrough.keySet().associateWith { letThrough.getLong(it) }
    }
    return map
}

private fun fieldsOf(json: JSONObject): Map<String, Any> = json.keys().asSequence().associateWith { key ->
    val value = json.get(key)
    if (value is JSONObject) fieldsOf(value) else value
}

/** As the desktop service names them: null where the port takes no guests, which an empty list would misstate. */
private fun guestsOf(status: Bundle): List<Map<String, Any>>? {
    val ids = status.getStringArray(ChannelKeys.PROXY_GUEST_IDS) ?: return null
    val ends = status.getLongArray(ChannelKeys.PROXY_GUEST_ENDS) ?: return null
    val local = status.getBooleanArray(ChannelKeys.PROXY_GUEST_LOCAL) ?: return null
    return ids.mapIndexed { index, id ->
        val guest = linkedMapOf<String, Any>("id" to id)
        if (ends[index] > 0L) guest["untilMillis"] = ends[index]
        if (local[index]) guest["localNetwork"] = true
        guest
    }
}

/** As the desktop service names it: absent where the config names neither a resolver nor how to reach one. */
private fun resolverOf(status: Bundle): Map<String, Any>? {
    val resolver = linkedMapOf<String, Any>()
    status.getString(ChannelKeys.SESSION_RESOLVER_ADDRESS)?.takeIf { it.isNotEmpty() }?.let { resolver["address"] = it }
    status.getString(ChannelKeys.SESSION_RESOLVER_TRANSPORT)?.takeIf { it.isNotEmpty() }?.let { resolver["transport"] = it }
    if (status.getBoolean(ChannelKeys.SESSION_SYSTEM_DNS)) resolver["systemDns"] = true
    return resolver.takeIf { it.isNotEmpty() }
}

/** [status] with the phone's addresses of now, when it shares a port, the same map otherwise. */
internal fun withNeighbourAddresses(
    status: Map<String, Any>,
    neighbourAddresses: () -> List<NeighbourAddress>,
): Map<String, Any> {
    val proxy = status["proxy"] as? Map<*, *> ?: return status
    if (proxy["shared"] != true) return status
    val fields = neighbourFields(neighbourAddresses())
    if (NEIGHBOUR_FIELDS.all { proxy[it] == fields[it] }) return status
    val refreshed = LinkedHashMap(proxy).apply {
        NEIGHBOUR_FIELDS.forEach(::remove)
        putAll(fields)
    }
    return LinkedHashMap(status).apply { put("proxy", refreshed) }
}

private val NEIGHBOUR_FIELDS = listOf("reachable", "addresses")

/** As the desktop service names them: `reachable` is the first of `addresses`, and neither is there without one. */
private fun neighbourFields(addresses: List<NeighbourAddress>): Map<String, Any> {
    val first = addresses.firstOrNull() ?: return emptyMap()
    return linkedMapOf(
        "reachable" to first.address,
        "addresses" to addresses.map { linkedMapOf("address" to it.address, "transport" to it.transport) },
    )
}

/** What nobody has said anything about yet, or a session that is gone: every flag false, every number zero. */
internal fun emptyStatus(state: TunnelState, network: Reachability): LinkedHashMap<String, Any> =
    statusMap(Bundle().apply { state.putInto(this) }, network)

/**
 * The service stamps the session's age and what is left of a pause only when a status changes, so a
 * snapshot handed out later counts both on by [elapsedMillis]: only an up session with a number and a
 * pause that holds do, or it would invent one, and a pause runs out only when the service says so.
 */
internal fun carriedClock(snapshot: Map<String, Any>, elapsedMillis: Long): Map<String, Any> {
    val connectedFor = (snapshot[STATUS_CONNECTED_FOR] as? Long)
        ?.takeIf { snapshot[STATUS_STATE] == TunnelState.CONNECTED.wire }
    val pauseLeft = (snapshot[STATUS_PAUSE_LEFT] as? Long)?.takeIf { it > 0L }
    if (connectedFor == null && pauseLeft == null) return snapshot
    return LinkedHashMap(snapshot).apply {
        connectedFor?.let { put(STATUS_CONNECTED_FOR, it + elapsedMillis) }
        pauseLeft?.let { put(STATUS_PAUSE_LEFT, (it - elapsedMillis).coerceAtLeast(1L)) }
    }
}
