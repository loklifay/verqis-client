package io.verqis.client.protocol

import io.verqis.client.util.DualPathMode
import org.json.JSONObject

/** Read by the service, never by an engine: digest, way in, terms, server, per-network servers, ways passed, refusal notices, notification. */
private val SESSION_KEYS = listOf(
    "sessionConfigDigest", "sessionVariant", "sessionTerms", "spareVariant", "description", "sessionCountry", "networkServers", "networkBase",
    "networkMoved", "passedWays",
    "blockedAppsNotify", "quietNotification", "anonymousNotification", "hiddenOnLockScreen", "notificationParts", "serverCircle"
)

/** What the router's classifier decides by, which it takes without a new interface. */
private val RULE_KEYS = listOf("domainRules", "splitTunnelDefault")

/** What the guard of the flows' owners reads while it runs. */
private val PAUSE_KEYS = listOf(AppPauses.CONFIG_KEY)

/** What `establish` fixes, so only a new interface takes it. */
private val APP_KEYS = listOf(
    "splitTunnelApps", "appSplitTunnelType", FlowOwnerGuard.CONFIG_KEY, "blockedApps", "blockedAppsOn",
    BlockedApps.NEW_SINCE_KEY
)

/** Another server under the same engine: its address, resolvers, keys, tunnel network and post-quantum peer. */
private val SERVER_KEYS = listOf(
    "hostName", "sessionServerId", "sessionContainer", "dns1", "dns2",
    "probedResolvers", "serverResolvers", "plainDnsNames", "mtu", "clientEntry", "pqPsk",
    "tunnelSubnets", "keptResolvers"
)

/** What runs beside the engine and reaches it without a new interface: hopping and cover. */
private val EXTRA_KEYS = listOf("portHopping", "trafficCover")

/** Why a config waits for a reconnect, in the words the desktop service answers with too. */
object LiveWait {
    const val RULES_SWITCH = "rules_switch"
    const val APP_MODE = "app_mode"
    const val NAME_REFUSAL = "name_refusal"
    const val RESOLVER = "resolver"
    const val LOCAL_NETWORK = "local_network"
    const val DNS = "dns"
    const val IPV6 = "ipv6"
    const val ENGINE = "engine"
    const val SERVER = "server"
    const val OTHER = "other"

    /** The order a config waiting for several reasons is named by. */
    val ORDER = listOf(RULES_SWITCH, APP_MODE, NAME_REFUSAL, RESOLVER, LOCAL_NETWORK, DNS, IPV6, ENGINE, SERVER, OTHER)

    /** The keys a session never takes while up, by what they change, the service holds the same table. */
    val KEYS = mapOf(
        "appSplitTunnelType" to APP_MODE,
        "bypassLocalNetwork" to LOCAL_NETWORK,
        "localNetworks" to LOCAL_NETWORK,
        "connectedLocalNetworks" to LOCAL_NETWORK,
        "localNetworkRoutes" to LOCAL_NETWORK,
        "dnsTransport" to DNS,
        "systemDns" to DNS,
        "resolveBypassLocally" to DNS,
        "tunnelOnlyDns" to DNS,
        "resolverRules" to DNS,
        "dnsRecords" to DNS,
        "ipv6Mode" to IPV6,
        "protocol" to ENGINE,
        "proxy" to ENGINE,
    )

    fun first(a: String?, b: String): String = if (a == null || ORDER.indexOf(a) <= ORDER.indexOf(b)) a ?: b else b
}

/**
 * What a session made of a config it was given. [flowsDropped]: it took it by raising its way out
 * anew, so the connections open before it reopened under it. [waitsFor] is a [LiveWait] when not
 * [applied], or null when nothing is known.
 */
data class LiveAnswer(val applied: Boolean, val flowsDropped: Boolean = false, val waitsFor: String? = null) {
    companion object {
        val TAKEN = LiveAnswer(true)
        val UNKNOWN = LiveAnswer(false)
        fun waits(reason: String) = LiveAnswer(false, waitsFor = reason)
    }
}

/** Between the running config and the one given: a [LiveChange] an engine can take while up, or a [LiveRefusal]. */
sealed interface LiveDifference

/** Something outside the live keys differs, [waitsFor] is the first of its [LiveWait] reasons. */
data class LiveRefusal(val waitsFor: String) : LiveDifference

/** The parts of a config that differ, every one of them live. */
data class LiveChange(
    val rules: Boolean,
    val apps: Boolean,
    val server: Boolean = false,
    val extras: Boolean = false
) : LiveDifference {
    companion object {
        /**
         * [documents] are keys of a core's own document, taken whole by a core restart, [servers] keys of
         * an engine's own data that only a rebuild takes, counted as the server.
         */
        fun between(
            running: JSONObject,
            next: JSONObject,
            documents: List<String> = emptyList(),
            servers: List<String> = emptyList()
        ): LiveDifference {
            val rules = RULE_KEYS + documents
            val server = SERVER_KEYS + servers
            refusalOf(running, next, liveKeys(documents, servers))?.let { return it }
            return LiveChange(
                rules = rules.any { differs(running, next, it) },
                apps = APP_KEYS.any { differs(running, next, it) },
                server = server.any { differs(running, next, it) },
                extras = EXTRA_KEYS.any { differs(running, next, it) }
            )
        }

        private fun liveKeys(documents: List<String>, servers: List<String>): Set<String> =
            (RULE_KEYS + documents + APP_KEYS + PAUSE_KEYS + SERVER_KEYS + servers + EXTRA_KEYS + SESSION_KEYS).toSet()

        /**
         * Key by key, so a live key such as a site list is never copied or written out. A key only one of
         * the two holds refuses even as JSON `null`, which names no reason of its own.
         */
        private fun refusalOf(running: JSONObject, next: JSONObject, live: Set<String>): LiveRefusal? {
            var found: String? = null
            for (key in running.keys().asSequence() + next.keys().asSequence().filterNot(running::has)) {
                if (key in live || key == DualPathMode.CONFIG_KEY && bothRoomy(running, next)) continue
                val reason = when {
                    spelled(running.opt(key)) != spelled(next.opt(key)) -> LiveWait.KEYS[key] ?: LiveWait.OTHER
                    running.has(key) != next.has(key) -> LiveWait.OTHER
                    else -> continue
                }
                found = LiveWait.first(found, reason)
            }
            return found?.let(::LiveRefusal)
        }

        /** The room for a second channel is made at the raise, and when to use it is the service's to decide. */
        private fun bothRoomy(running: JSONObject, next: JSONObject): Boolean =
            listOf(running, next).all { DualPathMode.of(it.optString(DualPathMode.CONFIG_KEY)) != DualPathMode.OFF }

        private fun spelled(value: Any?): String = when (value) {
            is String -> JSONObject.quote(value)
            is Number -> JSONObject.numberToString(value)
            else -> value.toString()
        }

        private fun differs(running: JSONObject, next: JSONObject, key: String): Boolean =
            running.opt(key)?.toString() != next.opt(key)?.toString()
    }
}
