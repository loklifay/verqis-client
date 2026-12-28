package io.verqis.client.xray

internal data class CoreReading(
    val received: Long = 0,
    val sent: Long = 0,
    val bypassReceived: Long = 0,
    val bypassSent: Long = 0,
    /** Of [received] and [sent], what the servers of selectors carried. */
    val selectorReceived: Long = 0,
    val selectorSent: Long = 0,
) {
    operator fun plus(other: CoreReading) = CoreReading(
        received + other.received,
        sent + other.sent,
        bypassReceived + other.bypassReceived,
        bypassSent + other.bypassSent,
        selectorReceived + other.selectorReceived,
        selectorSent + other.selectorSent,
    )

    operator fun minus(other: CoreReading) = CoreReading(
        received - other.received,
        sent - other.sent,
        bypassReceived - other.bypassReceived,
        bypassSent - other.bypassSent,
        selectorReceived - other.selectorReceived,
        selectorSent - other.selectorSent,
    )
}

/**
 * The session's totals across the cores it runs: a live change, a new socket after a network
 * change and a reconnect each start a core counting from zero, and the screen would read the
 * drop as a session that went quiet.
 */
internal class CoreTotals {
    private var closed = CoreReading()

    fun coreStopping(last: CoreReading) {
        closed += last
    }

    fun of(current: CoreReading): CoreReading = closed + current

    /**
     * Called when a swap moved tags between the tunnel, the bypass and neither: [before] summed as the
     * core counted until now, [after] the same counters summed as it counts from now.
     */
    fun retagged(before: CoreReading, after: CoreReading) {
        closed += before - after
    }

    fun sessionEnded() {
        closed = CoreReading()
    }
}

/** The core's counters, each read once, so one moment is summed alike under two sets of tags. */
internal class CoreCounters(private val core: XrayCore) {
    private val uplinks = HashMap<String, Long>()
    private val downlinks = HashMap<String, Long>()
    private val inboundUplinks = HashMap<String, Long>()

    /** As the core counts under [tags], with what was sent read off the interface where there is one. */
    fun summed(tags: CounterTags): CoreReading = CoreReading(
        received = tags.tunnel.sumOf(::downlink),
        sent = if (tags.inbound.isEmpty()) {
            tags.tunnel.sumOf(::uplink)
        } else {
            inboundUplinks.getOrPut(tags.inbound) { core.inboundUplink(tags.inbound) } - tags.elsewhere.sumOf(::uplink)
        },
        bypassReceived = tags.bypass.sumOf(::downlink),
        bypassSent = tags.bypass.sumOf(::uplink),
        selectorReceived = (tags.tunnel - tags.own).sumOf(::downlink),
        selectorSent = (tags.tunnel - tags.own).sumOf(::uplink),
    )

    private fun uplink(tag: String): Long = uplinks.getOrPut(tag) { core.uplink(tag) }

    private fun downlink(tag: String): Long = downlinks.getOrPut(tag) { core.downlink(tag) }
}
