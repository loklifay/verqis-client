package io.verqis.client.awg

import io.verqis.client.protocol.HopBand
import io.verqis.client.protocol.TrafficCover
import io.verqis.client.protocol.strings
import io.verqis.client.util.DualPathMode
import io.verqis.client.wireguard.optionalInt
import java.net.InetAddress
import org.json.JSONObject

private const val PORT_HOPPING = HopBand.CONFIG_KEY
private const val TRAFFIC_COVER = "trafficCover"
private const val PQ_PSK = "pqPsk"
private const val DUAL_PATH = DualPathMode.CONFIG_KEY

/** `off` and anything unknown leave no room for a second channel. */
private val DUAL_PATH_ON = setOf("handover", "always")

/** The peer the post-quantum key is exchanged with inside the tunnel. */
internal data class PostQuantumPeer(val address: String, val port: Int)

/** Only a band wider than one port is a plan. A field that is there and does not read is a bad config. */
internal fun hopBandOf(config: JSONObject): HopBand {
    val block = config.optJSONObject(PORT_HOPPING) ?: return HopBand.NONE
    fun seconds(name: String) = block.optionalInt(name, "$PORT_HOPPING.$name") ?: 0
    val band = HopBand(seconds("from"), seconds("to"), seconds("minPeriod"), seconds("maxPeriod"), seconds("settleFor"))
    return if (band.wanted) band else HopBand.NONE
}

/** Without targets of its own the cover goes to the config's resolvers. */
internal fun trafficCoverOf(config: JSONObject, resolvers: List<InetAddress>): TrafficCover {
    val block = config.optJSONObject(TRAFFIC_COVER) ?: return TrafficCover.NONE
    val mode = block.optString("mode")
    if (mode.isEmpty()) return TrafficCover.NONE
    fun number(name: String) = block.optionalInt(name, "$TRAFFIC_COVER.$name") ?: 0
    val targets = block.optJSONArray("targets").strings("$TRAFFIC_COVER.targets")
    return TrafficCover(
        mode,
        number("minSize"),
        number("maxSize"),
        number("minPeriod"),
        number("maxPeriod"),
        number("quietFor"),
        if (targets.isEmpty()) resolvers.wireList() else targets.joinToString(","),
    )
}

internal fun postQuantumPeerOf(config: JSONObject): PostQuantumPeer? {
    val block = config.optJSONObject(PQ_PSK) ?: return null
    val address = block.optString("address")
    val port = block.optionalInt("port", "$PQ_PSK.port") ?: 0
    return if (address.isEmpty() || port <= 0) null else PostQuantumPeer(address, port)
}

internal fun takesSecondChannelIn(config: JSONObject): Boolean = config.optString(DUAL_PATH) in DUAL_PATH_ON
