package io.verqis.client.service

import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

const val ANONYMOUS_KEY = "anonymousNotification"

/**
 * Sets the choice in this config and in every config it carries: the servers of networks, their base, the circle.
 * False where all of them had it.
 */
internal fun JSONObject.hideServerName(hidden: Boolean): Boolean {
    var changed = false
    for (key in keys().asSequence().toList()) {
        when (val value = opt(key)) {
            is JSONObject -> changed = value.hideServerName(hidden) || changed
            is JSONArray -> changed = value.hideServerName(hidden) || changed
            is String -> if (key == "config") {
                val next = hidingServerName(value, hidden)
                if (next != value) {
                    put(key, next)
                    changed = true
                }
            }
            is Boolean -> if (key == ANONYMOUS_KEY && value != hidden) {
                put(key, hidden)
                changed = true
            }
        }
    }
    return changed
}

internal fun JSONArray.hideServerName(hidden: Boolean): Boolean =
    (0 until length()).count { optJSONObject(it)?.hideServerName(hidden) == true } > 0

/** The same text where nothing changes, or where it does not parse. */
internal fun hidingServerName(config: String, hidden: Boolean): String = try {
    val parsed = JSONObject(config)
    if (parsed.hideServerName(hidden)) parsed.toString() else config
} catch (e: JSONException) {
    config
}
