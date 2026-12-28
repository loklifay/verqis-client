package io.verqis.client.awg

import android.content.Context
import io.verqis.client.util.GeoTables
import io.verqis.client.util.RuleLists
import org.json.JSONArray
import org.json.JSONObject

/** Shared with the desktop service. */
internal const val DOMAIN_RULES = "domainRules"
internal const val SPLIT_TUNNEL_DEFAULT = "splitTunnelDefault"

/** Carried through unread: a contract between the client and the router. */
internal const val DPI_BYPASS = "dpiBypass"

/**
 * Absent means neither write nor collect learned names. An empty list means learn from nothing.
 */
internal const val DPI_AUTO_LIST = "dpiAutoList"

/** Absent for a single set, which then writes learned names with [DPI_BYPASS] too. */
internal const val DPI_CLIMB = "dpiClimb"

/** The client's mark of each set of [DPI_CLIMB], so a learned rung follows its set when the climb is reordered. */
internal const val DPI_CLIMB_MARKS = "dpiClimbMarks"

/** Per-service strategies and voice datagram shapes, carried through unread. */
internal const val DPI_STRATEGIES = "dpiStrategies"
internal const val DPI_CONTENT = "dpiContent"

/** What the router reads per flow and so takes in a running session. */
internal val DPI_LIVE_KEYS =
    listOf(DPI_BYPASS, DPI_CLIMB, DPI_CLIMB_MARKS, DPI_STRATEGIES, DPI_CONTENT, STALLED_TO_TUNNEL)

/** A flag of its own: Telegram is reached by address, not by name. */
internal const val TELEGRAM_RELAY = "telegramRelay"

/** Cloudflare-fronted domains tried first where a network poisons DNS for `telegram.org`. */
internal const val TELEGRAM_FRONTING = "telegramFronting"

/** Hosts of the person's own Cloudflare Workers, then fronted domains a community shares. */
internal const val TELEGRAM_WORKERS = "telegramWorkers"
internal const val TELEGRAM_COMMUNITY = "telegramCommunity"

/** Plain, TLS or HTTPS. The router builds its resolver from this same document. */
internal const val DNS_TRANSPORT = "dnsTransport"

/** No resolver is asked past the tunnel, not even when the ones inside it are silent. */
internal const val TUNNEL_ONLY_DNS = "tunnelOnlyDns"

/** Zones the server catches only in plain DNS through the tunnel, whatever the transport. */
internal const val PLAIN_DNS_NAMES = "plainDnsNames"

/** Names the router's resolver answers itself, carried through unread. */
internal const val DNS_RECORDS = "dnsRecords"

/** Resolvers the system may ask openly alone, a public one beside the server's own. */
internal const val PLAIN_RESOLVERS = "plainResolvers"

/** A STUN binding request the rules sent past the tunnel goes into it instead. */
internal const val STUN_IN_TUNNEL = "stunInTunnel"

/** A site that keeps dying past the tunnel goes into it until the session ends. */
internal const val STALLED_TO_TUNNEL = "stalledToTunnel"

/** Which resolver answers for a name, carried through unread. */
internal const val RESOLVER_RULES = "resolverRules"

/** A name that leaves past the tunnel is asked at the resolver of the network under it. */
internal const val RESOLVE_BYPASS_LOCALLY = "resolveBypassLocally"

/** The zones only the local network answers are asked there, as the LAN bypass sends its traffic. */
internal const val LOCAL_NAMES = "localNames"

private val NAME_RULE_KINDS = setOf("domain", "zone", "regex", "list", "geosite")

/** The kinds of rule that read a downloaded table, each a table of its name. */
private val TABLE_KINDS = listOf("geoip", "geosite")

/** The router's policy as it takes one, and whether that policy [needsResolver] of the session's own. */
internal class RouterPolicy(val document: String, val needsResolver: Boolean)

/**
 * Names decided by a rule, answered by a record, asked elsewhere or over an encrypted transport need
 * a resolver of the session's own, else the device resolves as usual. A session that is not
 * [tunnelled] asks the resolvers chosen for it whichever way its names go.
 */
internal fun policyOf(context: Context, config: JSONObject, tunnelled: Boolean): RouterPolicy {
    val rules = config.optJSONArray(DOMAIN_RULES) ?: JSONArray()
    val transport = config.optString(DNS_TRANSPORT)
    val records = config.optJSONArray(DNS_RECORDS)?.takeIf { it.length() > 0 }
    val resolverRules = config.optJSONArray(RESOLVER_RULES)?.takeIf { tunnelled && it.length() > 0 }
    val localNames = tunnelled && config.optBoolean("bypassLocalNetwork") && !config.optBoolean(TUNNEL_ONLY_DNS)
    val document = JSONObject().apply {
        put("default", config.optString(SPLIT_TUNNEL_DEFAULT))
        put("rules", rules)
        for (kind in TABLE_KINDS) {
            val tables = tablesOf(rules, kind)
            if ("" in tables) {
                GeoTables.table(context, kind)?.let { put("${kind}Path", it.absolutePath) }
            }
            val providerTables = JSONObject()
            for (digest in tables - "") {
                GeoTables.providerTable(context, kind, digest)?.let {
                    providerTables.put(digest, it.absolutePath)
                }
            }
            if (providerTables.length() > 0) put("${kind}Tables", providerTables)
        }
        val lists = JSONObject()
        for (digest in ruleListDigests(rules)) {
            RuleLists.list(context, digest)?.let { lists.put(digest, it.absolutePath) }
        }
        if (lists.length() > 0) put("ruleLists", lists)
        config.optJSONObject(DPI_BYPASS)?.let { put("dpi", it) }
        config.optJSONArray(DPI_AUTO_LIST)?.let {
            put("auto", JSONObject().apply { put("names", it) })
        }
        config.optJSONArray(DPI_CLIMB)?.let { put("dpiClimb", it) }
        config.optJSONArray(DPI_CLIMB_MARKS)?.let { put(DPI_CLIMB_MARKS, it) }
        config.optJSONObject(DPI_STRATEGIES)?.let { put(DPI_STRATEGIES, it) }
        config.optJSONArray(DPI_CONTENT)?.let { put(DPI_CONTENT, it) }
        if (config.optBoolean(TELEGRAM_RELAY)) put(TELEGRAM_RELAY, true)
        config.optJSONArray(TELEGRAM_FRONTING)?.let { put(TELEGRAM_FRONTING, it) }
        config.optJSONArray(TELEGRAM_WORKERS)?.let { put(TELEGRAM_WORKERS, it) }
        config.optJSONArray(TELEGRAM_COMMUNITY)?.let { put(TELEGRAM_COMMUNITY, it) }
        if (transport.isNotEmpty()) put(DNS_TRANSPORT, transport)
        if (config.optBoolean(TUNNEL_ONLY_DNS)) put(TUNNEL_ONLY_DNS, true)
        config.optJSONArray(PLAIN_DNS_NAMES)?.let { put(PLAIN_DNS_NAMES, it) }
        resolverRules?.let { put(RESOLVER_RULES, it) }
        if (tunnelled && config.optBoolean(RESOLVE_BYPASS_LOCALLY)) put(RESOLVE_BYPASS_LOCALLY, true)
        if (localNames) put(LOCAL_NAMES, true)
        records?.let { put(DNS_RECORDS, it) }
        config.optJSONArray(PLAIN_RESOLVERS)?.let { put(PLAIN_RESOLVERS, it) }
        if (config.optBoolean(STUN_IN_TUNNEL)) put(STUN_IN_TUNNEL, true)
        if (tunnelled && config.optBoolean(STALLED_TO_TUNNEL)) put(STALLED_TO_TUNNEL, true)
    }.toString()
    return RouterPolicy(
        document,
        namesDecideAnything(rules) || isEncrypted(transport) || records != null || resolverRules != null || localNames
    )
}

/** The policy for the next router without the learned [name], null for every name. */
internal fun RouterPolicy.withoutAutoName(name: String?): RouterPolicy {
    val parsed = JSONObject(document)
    val auto = parsed.optJSONObject("auto") ?: return this
    auto.withoutName("names", name)
    return RouterPolicy(parsed.toString(), needsResolver)
}

/** Takes [name], or every one where null, off the learned names a config carries, those of each network included. */
fun JSONObject.forgetAutoBypass(name: String?) {
    withoutName(DPI_AUTO_LIST, name)
    val networks = optJSONArray(DPI_NETWORK_RUNGS) ?: return
    for (index in 0 until networks.length()) networks.optJSONObject(index)?.withoutName("names", name)
}

/** The list stays, empty as it may be: without one a session learns nothing. */
private fun JSONObject.withoutName(key: String, name: String?) {
    val names = optJSONArray(key) ?: return
    val kept = (0 until names.length()).map(names::get).filter { name != null && (it as? JSONObject)?.optString("name") != name }
    put(key, JSONArray(kept))
}

/** The router validates the value and refuses to forward in the open. Here only presence matters. */
private fun isEncrypted(transport: String): Boolean = transport.isNotEmpty() && transport != "plain"

/** An address rule is decided by a flow's first packet and needs no resolver. */
private fun namesDecideAnything(rules: JSONArray): Boolean =
    (0 until rules.length()).any { rules.optJSONObject(it)?.optString("kind") in NAME_RULE_KINDS }

/**
 * The tables the rules of [kind] read, by digest, empty is the device's own. A rule whose table is
 * missing fails the session in the router.
 */
private fun tablesOf(rules: JSONArray, kind: String): Set<String> {
    val tables = mutableSetOf<String>()
    for (index in 0 until rules.length()) {
        val rule = rules.optJSONObject(index) ?: continue
        if (rule.optString("kind") == kind) tables += rule.optString("table")
    }
    return tables
}

/** The lists the list rules name, by digest. A rule whose list is missing fails the session in the router. */
private fun ruleListDigests(rules: JSONArray): Set<String> {
    val digests = mutableSetOf<String>()
    for (index in 0 until rules.length()) {
        val rule = rules.optJSONObject(index) ?: continue
        if (rule.optString("kind") == "list") digests += rule.optString("value")
    }
    return digests
}
