package io.verqis.client.service

import io.verqis.client.util.PassedWays
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/**
 * The next way into the session's own server, left by the window for a session whose way goes silent
 * with no window there to leave it. [through] is the server it enters by, empty for none.
 */
internal class SpareWay private constructor(private val config: JSONObject, val through: String) {

    val family: TunnelFamily? = TunnelFamily.of(config.optString("protocol"))

    /**
     * The config to raise. The rules of networks go on with it as their base, and so does the circle. [passed]
     * keeps a rule naming the container just left from forcing it again here.
     */
    fun raise(networkServers: JSONArray?, base: Pair<String, String>?, circle: ServerCircle?, passed: PassedWays? = null): JSONObject {
        val target = JSONObject(config.toString())
        passed?.let { it.copy(containers = it.containers - target.optString("sessionContainer")) }
            ?.takeIf { it.containers.isNotEmpty() }
            ?.let { target.put(PassedWays.CONFIG_KEY, it.toJson()) }
        if (networkServers != null && base != null) {
            val serverId = target.optString("sessionServerId")
            val (baseId, baseConfig) = if (base.first == serverId) serverId to networkBaseOf(target) else base
            target.put("networkServers", networkServers)
                .put("networkBase", JSONObject().put("sessionServerId", baseId).put("config", baseConfig))
        }
        circle?.let { target.put(ServerCircle.CONFIG_KEY, it.entries) }
        return target
    }

    companion object {
        const val CONFIG_KEY = "spareVariant"

        /** Null for a way into another server or one no engine here raises. */
        fun of(session: JSONObject): SpareWay? {
            val entry = session.optJSONObject(CONFIG_KEY) ?: return null
            val config = entry.optJSONObject("config") ?: return null
            val serverId = config.optString("sessionServerId")
            if (serverId.isEmpty() || serverId != session.optString("sessionServerId")) return null
            val way = SpareWay(config, entry.optString("through"))
            return way.takeIf { it.family?.owner == ServiceOwner.AWG || it.family?.owner == ServiceOwner.XRAY }
        }

        /** The server the spare way of [text] enters by, null for none. */
        fun through(text: String): String? = try {
            JSONObject(text).optJSONObject(CONFIG_KEY)?.optString("through")
        } catch (e: JSONException) {
            null
        }

        /** [text] without its spare way. Null where it carries none or does not parse. */
        fun without(text: String): String? {
            val config = try {
                JSONObject(text)
            } catch (e: JSONException) {
                return null
            }
            return if (config.remove(CONFIG_KEY) == null) null else config.toString()
        }
    }
}
