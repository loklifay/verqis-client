package io.verqis.client.xray

import org.json.JSONArray
import org.json.JSONObject

/** The plain direct outbound, and the one that writes handshakes for the DPI bypass. */
private val BYPASS_TAGS = setOf("direct", "direct-dpi")

/** A selector keeps its tag whether it leads to a server, past the tunnel or nowhere. */
private const val SELECTOR_PREFIX = "sel-"

/** The counters the session's traffic is read from, named by the document the core runs. */
internal data class CounterTags(
    /** Every outbound to a server: a balancer may carry the session on any of them. */
    val tunnel: List<String>,
    /** Those of [tunnel] the session goes by: a selector's server answers while the session is dead. */
    val own: List<String>,
    val bypass: List<String>,
    val elsewhere: List<String>,
    /** Empty for a proxy session, which has no interface to count. */
    val inbound: String,
) {
    companion object {
        val NONE = CounterTags(emptyList(), emptyList(), emptyList(), emptyList(), "")

        /** [named] are the outbounds Dart names for the session, all of them its own where it names none. */
        fun of(config: JSONObject, named: List<String> = emptyList()): CounterTags {
            val outbounds = config.optJSONArray("outbounds") ?: JSONArray()
            val tagged = (0 until outbounds.length())
                .mapNotNull { outbounds.optJSONObject(it) }
                .filter { it.optString("tag").isNotEmpty() }
            val tags = tagged.map { it.optString("tag") }
            // What another outbound goes through carries its bytes again.
            val dialledThrough = tagged.mapNotNull(::dialerOf).toSet()
            val tunnel = tagged
                .filterNot(XrayDocument::isLocal)
                .map { it.optString("tag") }
                .filter { it !in dialledThrough }
            val toServers = tunnel.toSet()
            val inbound = config.optJSONArray("inbounds")?.optJSONObject(0)
            return CounterTags(
                tunnel = tunnel,
                own = tunnel.filter { it in named }.ifEmpty { tunnel },
                bypass = tagged.filter(::passesTheTunnel).map { it.optString("tag") },
                elsewhere = tags.filter { it !in toServers },
                inbound = inbound?.takeIf { it.optString("protocol") == "tun" }?.optString("tag").orEmpty(),
            )
        }

        private fun dialerOf(outbound: JSONObject): String? =
            outbound.optJSONObject("streamSettings")?.optJSONObject("sockopt")?.optString("dialerProxy")

        private fun passesTheTunnel(outbound: JSONObject): Boolean {
            val tag = outbound.optString("tag")
            return tag in BYPASS_TAGS ||
                (tag.startsWith(SELECTOR_PREFIX) && outbound.optString("protocol").equals("freedom", ignoreCase = true))
        }
    }
}
