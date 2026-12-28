package io.verqis.client.wireguard

import org.json.JSONException
import org.json.JSONObject

private const val CLIENT_ENTRY = "clientEntry"

/** The loopback SOCKS5 port one engine reaches the first hop through, raised by another engine of the process. */
data class Door(val port: Int, val user: String, val password: String) {
    val address: String get() = "127.0.0.1:$port"

    companion object {
        /** Null where the entry names no door. A door missing a field is a JSON error. */
        fun of(entry: JSONObject): Door? {
            val door = entry.optJSONObject("door") ?: return null
            return Door(door.requiredInt("port", "door.port"), door.getString("user"), door.getString("password"))
        }
    }
}

/** A server of a chain, `clientEntry`: the one a session reaches its own server through. */
sealed interface ClientEntry {

    /** The server this one is itself reached through, null for the first of the chain. */
    val before: ClientEntry?

    class WireGuard(
        val family: WireGuardFamily,
        val data: JSONObject,
        val door: Door?,
        /** The packed addresses that leave from this server instead of going on, as the router reads them. */
        val stay: String = "",
        override val before: ClientEntry? = null,
    ) : ClientEntry

    /** An XRay core this process runs headless, its document as Dart wrote it. */
    class Xray(val document: String, val hostName: String, val door: Door, override val before: ClientEntry? = null) : ClientEntry

    companion object {
        /**
         * Null where the session has no first hop, or one of another protocol than these. A server before
         * that one is never left out: where it cannot be read, that is a JSON error.
         */
        fun of(config: JSONObject): ClientEntry? {
            val entry = config.optJSONObject(CLIENT_ENTRY) ?: return null
            val protocol = entry.optString("protocol").trim().lowercase()
            val before = if (entry.has(CLIENT_ENTRY)) {
                of(entry) ?: throw JSONException("A server of the chain cannot be read")
            } else {
                null
            }
            WireGuardFamily.of(protocol)?.let { family ->
                val data = entry.optJSONObject(family.dataKey) ?: return null
                return WireGuard(family, data, Door.of(entry), entry.optString("stayRanges"), before)
            }
            if (protocol != "xray") return null
            val document = entry.optJSONObject("xray_config_data")?.opt("config") as? String ?: return null
            val door = Door.of(entry) ?: return null
            return Xray(document, entry.optString("hostName"), door, before)
        }
    }
}
