package io.verqis.client.util

import io.verqis.client.util.NetworkFingerprint
import io.verqis.client.util.NetworkTransport
import org.json.JSONArray
import org.json.JSONObject

/** How long a new network has to stay before the session moves to its server. */
const val NETWORK_SERVER_SETTLE_MILLIS = 8_000L

/** A server and the container a session enters it by. */
data class NetworkWay(val serverId: String, val container: String = "") {
    /** By the server alone where either names no container. */
    fun same(other: NetworkWay): Boolean =
        serverId == other.serverId && (container == other.container || container.isEmpty() || other.container.isEmpty())

    companion object {
        fun of(config: JSONObject) = NetworkWay(config.optString("sessionServerId"), config.optString("sessionContainer"))
    }
}

/**
 * A server for every network of [transport], or only for the one [fingerprint] names.
 * [config] is the whole session the service raises there, as the app built it.
 * [named] is a choice of the container too, not only of the server.
 */
data class NetworkServerChoice(
    val transport: NetworkTransport,
    val fingerprint: NetworkFingerprint?,
    val way: NetworkWay,
    val config: String,
    val named: Boolean = false
)

/** The containers of the session's server that did not answer on [network] before the one it stands on was raised. */
data class PassedWays(val network: NetworkFingerprint, val containers: List<String>) {
    fun toJson(): JSONObject = JSONObject()
        .put(
            "network",
            JSONObject().put("transport", network.transport.name.lowercase())
                .putOpt("subnet", network.subnet).putOpt("gateway", network.gateway)
        )
        .put("containers", JSONArray(containers))

    companion object {
        const val CONFIG_KEY = "passedWays"

        fun of(config: JSONObject): PassedWays? {
            val entry = config.optJSONObject(CONFIG_KEY) ?: return null
            val network = entry.optJSONObject("network")?.let(::fingerprintOfEntry) ?: return null
            val containers = entry.optJSONArray("containers") ?: return null
            return PassedWays(network, (0 until containers.length()).map(containers::optString))
        }
    }
}

/** The session a move is judged against. [moved] is one a network's rule raised, on the way it names. */
data class NetworkStanding(val way: NetworkWay, val moved: Boolean = false, val passed: PassedWays? = null)

/**
 * Which session the device should hold where it stands. The base is the session the app raised,
 * a network with no choice of its own goes back to it. A manual choice on the tunnel holds
 * in the network it was made in, until the device is somewhere else.
 */
class NetworkServers(
    private val choices: List<NetworkServerChoice>,
    private val base: NetworkWay,
    private val baseConfig: String
) {
    private var heldIn: NetworkFingerprint? = null
    private var held = false

    val isEmpty: Boolean
        get() = choices.isEmpty()

    fun heldByHand(network: NetworkFingerprint?) {
        held = true
        heldIn = network
    }

    /**
     * The config to raise in [network], or null where [standing] stays or a hand holds it. A network nothing is
     * known about keeps whatever runs. A choice of the server alone leaves a way in a fallback took, and means the
     * way of the base where the app raised that very server.
     */
    fun configFor(network: NetworkFingerprint?, standing: NetworkStanding): String? {
        if (network == null) return null
        if (held) {
            if (network == heldIn) return null
            held = false
            heldIn = null
        }
        val chosen = choices.firstOrNull { it.fingerprint == network }
            ?: choices.firstOrNull { it.fingerprint == null && it.transport == network.transport }
        val choice = chosen?.takeIf { it.named || it.way.serverId != base.serverId }
        val target = choice?.way ?: base
        val config = choice?.config ?: baseConfig
        if (target.serverId != standing.way.serverId) return config
        val byContainer = choice == null || choice.named || standing.moved
        val passed = standing.passed?.takeIf { it.network == network }?.containers.orEmpty()
        return config.takeIf { byContainer && !target.same(standing.way) && target.container !in passed }
    }
}
