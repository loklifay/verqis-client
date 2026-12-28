package io.verqis.client.protocol

import org.json.JSONObject

/** Seconds, as the client states them, crosses a `Bundle` and a Go binding. */
data class HopBand(
    val from: Int,
    val to: Int,
    val minPeriod: Int,
    val maxPeriod: Int,
    val settleFor: Int
) {
    /** A band of one port stays where it stands. */
    val wanted: Boolean get() = to > from

    /** A `Bundle` has no records. */
    fun packed(): IntArray = intArrayOf(from, to, minPeriod, maxPeriod, settleFor)

    fun toJson(): JSONObject = JSONObject()
        .put("from", from)
        .put("to", to)
        .put("minPeriod", minPeriod)
        .put("maxPeriod", maxPeriod)
        .put("settleFor", settleFor)

    companion object {
        const val CONFIG_KEY = "portHopping"
        val NONE = HopBand(0, 0, 0, 0, 0)

        fun of(packed: IntArray?): HopBand =
            if (packed == null || packed.size < FIELDS) {
                NONE
            } else {
                HopBand(packed[0], packed[1], packed[2], packed[3], packed[4])
            }

        private const val FIELDS = 5
    }
}

/**
 * Sizes in bytes, periods in milliseconds, then the silence threshold. The targets are in-tunnel
 * addresses in order of preference. Mode and targets travel beside [packed].
 */
data class TrafficCover(
    val mode: String,
    val minSize: Int,
    val maxSize: Int,
    val minPeriod: Int,
    val maxPeriod: Int,
    val quietFor: Int,
    val targets: String
) {
    val wanted: Boolean get() = mode.isNotEmpty()

    fun packed(): IntArray = intArrayOf(minSize, maxSize, minPeriod, maxPeriod, quietFor)

    companion object {
        val NONE = TrafficCover("", 0, 0, 0, 0, 0, "")

        fun of(mode: String?, packed: IntArray?, targets: String?): TrafficCover =
            if (mode.isNullOrEmpty() || packed == null || packed.size < FIELDS) {
                NONE
            } else {
                TrafficCover(
                    mode,
                    packed[0],
                    packed[1],
                    packed[2],
                    packed[3],
                    packed[4],
                    targets.orEmpty()
                )
            }

        private const val FIELDS = 5
    }
}
