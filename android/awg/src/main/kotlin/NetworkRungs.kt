package io.verqis.client.awg

import io.verqis.client.util.NetworkFingerprint
import io.verqis.client.util.fingerprintOfEntry
import org.json.JSONArray
import org.json.JSONObject

/**
 * Per network, `{transport, subnet, gateway, names: [{name, rung, path, strategy, source}]}`, as the
 * client remembers them.
 */
internal const val DPI_NETWORK_RUNGS = "dpiNetworkRungs"

/** One name on one path — `4t`, `6t`, `4u`, `6u`, or empty for a hint — as the router learns it. */
private data class RungKey(val name: String, val path: String)

private data class Rung(val rung: Int, val strategy: String, val source: String)

/**
 * The rungs learned names reached on each network the client has seen them on, so a session that
 * moves back to one writes them as it left them there. The client keeps the table between sessions,
 * this keeps it while one runs.
 */
internal class NetworkRungs private constructor(
    private val table: MutableMap<NetworkFingerprint, MutableMap<RungKey, Rung>>,
) {

    private var current: NetworkFingerprint? = null

    /** What the list held on arriving at [current]: only a rung moved since was learned there. */
    private var arrived: Map<RungKey, Rung> = emptyMap()

    /**
     * The names to write on [network], as the router's `auto.names`, or null where there is nothing
     * to change: the same network again, or one never seen. [learned] is the session's own list, a
     * line `name\trung\t\tstrategy\t\tpath\tsource` per name and path.
     */
    @Synchronized
    fun moveTo(network: NetworkFingerprint?, learned: String): String? {
        if (network == null || network == current) return null
        val now = rungsOf(learned)
        current?.let { left ->
            val moved = now.filter { (key, rung) -> arrived[key]?.rung != rung.rung }
            if (moved.isNotEmpty()) table.getOrPut(left) { mutableMapOf() }.putAll(moved)
        }
        current = network
        val names = table[network].orEmpty()
        arrived = now + names
        if (names.isEmpty()) return null
        return JSONArray().apply {
            for ((key, rung) in names) {
                put(
                    JSONObject().put("name", key.name).put("rung", rung.rung).apply {
                        if (key.path.isNotEmpty()) put("path", key.path)
                        if (rung.strategy.isNotEmpty()) put("strategy", rung.strategy)
                        if (rung.source.isNotEmpty()) put("source", rung.source)
                    }
                )
            }
        }.toString()
    }

    /**
     * Forgets [name] on every network and path, or every name where it is null: a name taken off the
     * list must not be seeded again by the next network the session moves to.
     */
    @Synchronized
    fun forget(name: String?) {
        if (name == null) {
            table.clear()
            arrived = emptyMap()
            return
        }
        table.values.forEach { rungs -> rungs.keys.removeAll { it.name == name } }
        arrived = arrived.filterKeys { it.name != name }
    }

    /** A new session starts from the client's own list, on no network yet. */
    @Synchronized
    fun restart() {
        current = null
        arrived = emptyMap()
    }

    companion object {
        fun of(config: JSONObject): NetworkRungs {
            val entries = config.optJSONArray(DPI_NETWORK_RUNGS) ?: return NetworkRungs(mutableMapOf())
            val table = mutableMapOf<NetworkFingerprint, MutableMap<RungKey, Rung>>()
            for (index in 0 until entries.length()) {
                val entry = entries.optJSONObject(index) ?: continue
                val network = fingerprintOfEntry(entry) ?: continue
                val names = entry.optJSONArray("names") ?: continue
                val rungs = table.getOrPut(network) { mutableMapOf() }
                for (at in 0 until names.length()) {
                    val learned = names.optJSONObject(at) ?: continue
                    val name = learned.optString("name").ifBlank { null } ?: continue
                    rungs[RungKey(name, learned.optString("path"))] = Rung(
                        learned.optInt("rung"),
                        learned.optString("strategy"),
                        learned.optString("source"),
                    )
                }
            }
            return NetworkRungs(table)
        }

        private fun rungsOf(learned: String): Map<RungKey, Rung> = learned.lineSequence()
            .mapNotNull { line ->
                val parts = line.split('\t').map { it.trim() }
                val name = parts.first().ifBlank { null } ?: return@mapNotNull null
                RungKey(name, parts.getOrElse(5) { "" }) to Rung(
                    parts.getOrNull(1)?.toIntOrNull() ?: 0,
                    parts.getOrElse(3) { "" },
                    parts.getOrElse(6) { "" },
                )
            }
            .toMap()
    }
}
