package io.verqis.client.xray

import android.content.Context
import io.verqis.client.protocol.FlowOwners
import java.net.InetAddress
import org.json.JSONArray
import org.json.JSONObject

/** Names the package behind a flow for the `process` rules of the session's document. */
internal class FlowNamer(private val owners: FlowOwners, private val named: Set<String>) {

    /** Empty where the system names no owner. */
    fun name(network: String, sourceIP: String, sourcePort: Long, targetIP: String, targetPort: Long): String {
        val protocol = FlowOwners.protocolOf(network) ?: return ""
        val source = addressOf(sourceIP) ?: return ""
        val target = addressOf(targetIP) ?: return ""
        val uid = owners.uidOf(protocol, source, sourcePort, target, targetPort) ?: return ""
        return chosen(owners.packagesOf(uid), named)
    }

    private fun addressOf(text: String): InetAddress? = runCatching { InetAddress.getByName(text) }.getOrNull()

    companion object {
        /** Null for a document without a process rule, whose flows the core never asks about. */
        fun of(context: Context, document: JSONObject): FlowNamer? {
            val named = namedIn(document)
            if (named.isEmpty()) return null
            return FlowOwners.of(context)?.let { FlowNamer(it, named) }
        }

        /** The core reads a rule's `process` as one name or a list. */
        internal fun namedIn(document: JSONObject): Set<String> {
            val rules = document.optJSONObject("routing")?.optJSONArray("rules") ?: JSONArray()
            return (0 until rules.length()).flatMap { at ->
                val rule = rules.optJSONObject(at) ?: return@flatMap emptyList()
                val names = rule.optJSONArray("process")
                    ?: return@flatMap listOfNotNull(rule.optString("process").ifEmpty { null })
                (0 until names.length()).mapNotNull { names.optString(it).ifEmpty { null } }
            }.toSet()
        }

        /** Of the packages a uid is shared by, the one a rule names, else the first. */
        internal fun chosen(packages: List<String>, named: Set<String>): String =
            packages.firstOrNull { it in named } ?: packages.firstOrNull().orEmpty()
    }
}
