package io.verqis.client.service

import io.verqis.client.util.PassedWays
import io.verqis.client.wireguard.AnsweringAddress
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/** One server of a [ServerCircle]. [config] is the circle's own entry, only read and copied to be raised. */
class CircleStop(val serverId: String, val server: WidgetServer, internal val config: JSONObject)

/**
 * The servers the notification's «Change server» steps through, in the order the window lists them.
 * [entries] is kept as given, so a session raised on the next server carries the same circle on.
 */
class ServerCircle private constructor(val entries: JSONArray, private val stops: List<CircleStop>) {

    /** Every other stop, round the circle from the one after [current], or from the first where [current] is not in it. */
    fun allAfter(current: String): List<CircleStop> {
        val at = stops.indexOfFirst { it.serverId == current }
        return stops.indices.map { stops[(at + 1 + it).mod(stops.size)] }.filter { it.serverId != current }
    }

    /** Null where every stop is [current]. */
    fun after(current: String): CircleStop? = allAfter(current).firstOrNull()

    fun stop(serverId: String): CircleStop? = stops.firstOrNull { it.serverId == serverId }

    /**
     * [stop]'s config chosen by hand: the rules of networks go on with [stop] as their base, and the circle goes on.
     * Throws [JSONException] for a stop that does not parse.
     */
    fun raise(stop: CircleStop, networkServers: JSONArray?): JSONObject {
        val target = JSONObject(stop.config.toString())
        networkServers?.let {
            val base = JSONObject().put("sessionServerId", stop.serverId).put("config", networkBaseOf(target))
            target.put("networkServers", it).put("networkBase", base)
        }
        return target.put(CONFIG_KEY, entries)
    }

    companion object {
        const val CONFIG_KEY = "serverCircle"

        /** Null for no list, or for one with no stop whose config names its server. */
        fun of(entries: JSONArray?): ServerCircle? {
            if (entries == null) return null
            val stops = (0 until entries.length()).mapNotNull { index ->
                val config = entries.optJSONObject(index)?.optJSONObject("config") ?: return@mapNotNull null
                val server = widgetServerOf(config) ?: return@mapNotNull null
                CircleStop(server.id, server, config)
            }
            return if (stops.isEmpty()) null else ServerCircle(entries, stops)
        }
    }
}

/** Null for a config that names no server. */
internal fun widgetServerOf(config: JSONObject): WidgetServer? {
    val serverId = config.optString("sessionServerId").ifEmpty { return null }
    return WidgetServer(
        serverId,
        config.optString("description"),
        config.optString("sessionCountry").ifEmpty { null },
        TunnelFamily.of(config.optString("protocol"))
    )
}

/**
 * [config] as the base the rules of networks return to, every one of them made here. It keeps neither the rules
 * it was raised with nor what was for that one start: the address that answered, the spare way, the ways passed.
 */
internal fun networkBaseOf(config: String): String = try {
    networkBaseOf(JSONObject(config))
} catch (e: JSONException) {
    config
}

/** The same of a [config] already parsed, which stays as it is. */
internal fun networkBaseOf(config: JSONObject): String {
    val kept = config.keys().asSequence().filter { it !in NOT_OF_THE_BASE }.toList()
    return JSONObject(config, kept.toTypedArray()).toString()
}

private val NOT_OF_THE_BASE = setOf(
    "networkServers", "networkBase", NETWORK_MOVED_KEY, PassedWays.CONFIG_KEY, SpareWay.CONFIG_KEY, AnsweringAddress.KEY
)

/** Set on a session a network's rule raised: the window takes its container as the chosen one. */
internal const val NETWORK_MOVED_KEY = "networkMoved"
