package io.verqis.client.xray

import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/**
 * The rewrite the app makes of the XRay documents it stores, held to cases shared with the desktop service: a
 * session kept before the core read only flat outbounds is raised without the app.
 */
object XrayProxies {

    private const val CONFIG = "config"
    private const val USERS = "users"
    private const val MUX = "mux"
    private const val MULTIPLEX = "multiplex"

    /** What the core called the limits of a Mux until December 2026, and passes over now. */
    private val RENAMED_LIMITS = mapOf("concurrency" to "maxInnerConns", "xudpConcurrency" to "xudpMaxInnerConns")

    /** [text] with every XRay document it carries in the form the core reads, [text] itself when none changed. */
    fun sessionWithCurrentProxies(text: String): String {
        val session = objectOf(text) ?: return text
        return if (currentSession(session)) session.toString() else text
    }

    private fun currentSession(session: JSONObject): Boolean {
        var changed = false
        for (key in DOCUMENT_KEYS) {
            session.optJSONObject(key)?.let { changed = currentText(it, ::currentProxies) || changed }
        }
        session.optJSONObject("clientEntry")?.let { changed = currentSession(it) || changed }
        session.optJSONObject("networkBase")?.let { changed = currentNested(it) || changed }
        session.optJSONArray("networkServers")?.let { rules ->
            for (index in 0 until rules.length()) {
                rules.optJSONObject(index)?.let { changed = currentNested(it) || changed }
            }
        }
        return changed
    }

    /** The session under `config`, which the desktop service keeps as an object and this one as its text. */
    private fun currentNested(holder: JSONObject): Boolean =
        holder.optJSONObject(CONFIG)?.let(::currentSession) ?: currentText(holder, ::currentSession)

    private fun currentText(holder: JSONObject, rewrite: (JSONObject) -> Boolean): Boolean {
        val document = (holder.opt(CONFIG) as? String)?.let(::objectOf) ?: return false
        if (!rewrite(document)) return false
        holder.put(CONFIG, document.toString())
        return true
    }

    /** Puts each proxy outbound's one server in its settings and its Mux in `settings.multiplex`. */
    internal fun currentProxies(document: JSONObject): Boolean {
        val outbounds = document.optJSONArray("outbounds") ?: return false
        var changed = false
        for (index in 0 until outbounds.length()) {
            val outbound = outbounds.optJSONObject(index) ?: continue
            val flat = flatServer(outbound)
            val moved = multiplexInSettings(outbound)
            changed = renamedMultiplex(outbound) || moved || flat || changed
        }
        return changed
    }

    private enum class Users { NONE, ONE, AT_MOST_ONE }

    private fun nestingOf(outbound: JSONObject): Pair<String, Users>? = when (protocolOf(outbound)) {
        "vless", "vmess" -> "vnext" to Users.ONE
        "trojan", "shadowsocks" -> "servers" to Users.NONE
        "socks", "http" -> "servers" to Users.AT_MOST_ONE
        else -> null
    }

    /** A list of more than one server or user is left as it is, for the core to refuse. */
    private fun flatServer(outbound: JSONObject): Boolean {
        val (list, users) = nestingOf(outbound) ?: return false
        val settings = outbound.optJSONObject("settings") ?: return false
        if (!settings.has(list)) return false
        if (!settings.isNull("address")) {
            settings.remove(list)
            return true
        }
        val server = single(settings.opt(list)) ?: return false
        val listedUsers = server.opt(USERS).takeUnless { it == JSONObject.NULL }
        val user = when {
            users == Users.NONE -> JSONObject()
            users == Users.AT_MOST_ONE && (listedUsers == null || (listedUsers as? JSONArray)?.length() == 0) ->
                JSONObject()
            else -> single(listedUsers) ?: return false
        }
        settings.remove(list)
        val flat = JSONObject()
        for (key in server.keys()) {
            if (key != USERS) flat.put(key, server.opt(key))
        }
        for (source in listOf(user, settings)) {
            for (key in source.keys()) flat.put(key, source.opt(key))
        }
        outbound.put("settings", flat)
        return true
    }

    /**
     * Only VLESS and VMess take Mux. A core without `settings.multiplex` reads an absent concurrency as 8
     * and a negative one as TCP past Mux.
     */
    private fun multiplexInSettings(outbound: JSONObject): Boolean {
        if (!outbound.has(MUX)) return false
        val mux = outbound.remove(MUX) as? JSONObject ?: JSONObject()
        val settings = outbound.optJSONObject("settings")
        if (boolOf(mux.opt("enabled")) != true ||
            protocolOf(outbound) !in setOf("vless", "vmess") ||
            settings == null ||
            settings.has(MULTIPLEX)
        ) {
            return true
        }
        val concurrency = intOf(mux.opt("concurrency")) ?: 0
        settings.put(
            MULTIPLEX,
            JSONObject()
                .put("maxInnerConns", if (concurrency == 0) 8 else concurrency.coerceAtLeast(0))
                .put("xudpMaxInnerConns", (intOf(mux.opt("xudpConcurrency")) ?: 0).coerceAtLeast(0))
                .apply { textOf(mux.opt("xudpProxyUDP443"))?.let { put("xudpProxyUDP443", it) } }
        )
        return true
    }

    private fun renamedMultiplex(outbound: JSONObject): Boolean {
        val multiplex = outbound.optJSONObject("settings")?.optJSONObject(MULTIPLEX) ?: return false
        var changed = false
        for ((former, current) in RENAMED_LIMITS) {
            if (!multiplex.has(former)) continue
            val value = multiplex.remove(former)
            if (!multiplex.has(current)) multiplex.put(current, value)
            changed = true
        }
        return changed
    }

    private fun protocolOf(outbound: JSONObject): String = outbound.optString("protocol").lowercase()

    private fun single(list: Any?): JSONObject? =
        (list as? JSONArray)?.takeIf { it.length() == 1 }?.opt(0) as? JSONObject

    private fun objectOf(text: String): JSONObject? = try {
        JSONObject(text)
    } catch (e: JSONException) {
        null
    }

    private fun boolOf(value: Any?): Boolean? = when (value) {
        is Boolean -> value
        is Number -> value.toDouble() != 0.0
        "true", "1" -> true
        "false", "0" -> false
        else -> null
    }

    private fun intOf(value: Any?): Int? = when (value) {
        is Number -> value.toInt()
        is String -> value.trim().toIntOrNull()
        else -> null
    }

    private fun textOf(value: Any?): String? = when (value) {
        is String -> value.ifEmpty { null }
        is Number, is Boolean -> value.toString()
        else -> null
    }
}
