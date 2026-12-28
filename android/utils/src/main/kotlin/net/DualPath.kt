package io.verqis.client.util

import io.verqis.client.util.NetworkTransport

/** The wire value travels in the config and back in the statistics: a contract with the screen. */
enum class DualPathMode(val wire: String) {
    OFF("off"),

    /** Duplicates only while the first link fails and briefly after, sparing the radio and the bill. */
    HANDOVER("handover"),

    ALWAYS("always");

    companion object {
        const val CONFIG_KEY = "dualPath"

        fun of(wire: String?): DualPathMode = entries.firstOrNull { it.wire == wire } ?: OFF
    }
}

/** How long the second link stays after the first one is carrying again. */
const val DUAL_PATH_HOLD_MILLIS = 20_000L

/**
 * What [DualPathMode.ALWAYS] may send and receive over a metered second link in one session. Past
 * it a metered link comes back only while the first one fails, as under [DualPathMode.HANDOVER].
 * Binary, as the screen counts the volume it calls «200 MB».
 */
const val DUAL_PATH_METERED_BUDGET = 200L * 1024 * 1024

/** A metered second link carries without limit. */
const val NO_METERED_CEILING = -1L

class DualPathPolicy(
    private val holdMillis: Long = DUAL_PATH_HOLD_MILLIS,
    private val budget: Long = DUAL_PATH_METERED_BUDGET
) {

    var mode: DualPathMode = DualPathMode.OFF
        private set

    private var failing = false
    private var healthyAt = 0L
    private var stalledUntil = 0L
    private var stallSpent = false

    /** [DUAL_PATH_METERED_BUDGET] is used up, only a new session gives it back. */
    var budgetSpent = false
        private set

    // The engine's count covers the whole session, links that came before included.
    private var engineMeteredBytes = 0L
    private var meteredBytes = 0L

    fun setMode(mode: DualPathMode) {
        this.mode = mode
    }

    fun newSession() {
        budgetSpent = false
        engineMeteredBytes = 0L
        meteredBytes = 0L
    }

    /**
     * Spends what the engine charged as metered since the last count, judged per datagram by the
     * cost of its link at the moment. A count that fell is an engine raised again. Answers true once,
     * when [DualPathMode.ALWAYS] has just spent the budget.
     */
    fun countSecondLink(engineMetered: Long): Boolean {
        val moved = if (engineMetered >= engineMeteredBytes) engineMetered - engineMeteredBytes else engineMetered
        engineMeteredBytes = engineMetered
        meteredBytes += moved
        if (mode != DualPathMode.ALWAYS || budgetSpent || meteredBytes < budget) return false
        budgetSpent = true
        return true
    }

    /** The engine stopped at [meteredCeiling] before a count saw it, true when that spent the budget. */
    fun spentByEngine(): Boolean {
        if (mode != DualPathMode.ALWAYS || budgetSpent) return false
        budgetSpent = true
        return true
    }

    /**
     * Where the engine's own count of metered bytes is to stop, so that bytes moved between two
     * counts cannot run past the budget. Only [DualPathMode.ALWAYS] has one: a link raised for a
     * first one that fails must carry whatever it costs.
     */
    fun meteredCeiling(): Long =
        if (mode != DualPathMode.ALWAYS || budgetSpent) NO_METERED_CEILING else engineMeteredBytes + budget - meteredBytes

    /**
     * Going, gone or no longer validated. It has to come before the network changes: once the
     * system picks another, the session's socket has followed it and what was in flight is lost.
     */
    fun failing() {
        failing = true
        healthyAt = 0L
    }

    fun healthy(now: Long) {
        if (!failing) return
        failing = false
        healthyAt = now
    }

    /**
     * A lossy Wi-Fi stays validated, and without acknowledgements a bad link looks like a dead
     * server, so one stall buys one hold, re-armed only once something arrives.
     */
    fun stalled(now: Long) {
        if (stallSpent) return
        stallSpent = true
        stalledUntil = now + holdMillis
    }

    fun carrying() {
        stallSpent = false
    }

    /** [secondFree]: the second link would be one the device does not count as metered. */
    fun wants(now: Long, secondFree: Boolean = false): Boolean = when {
        mode == DualPathMode.OFF -> false
        always(secondFree) -> true
        else -> failing || holding(now) || stalling(now)
    }

    /** Zero when only an event can change [wants], otherwise the later of the two holds. */
    fun decidesAgainAt(now: Long, secondFree: Boolean = false): Long {
        if (mode == DualPathMode.OFF || always(secondFree)) return 0L
        val hold = if (holding(now)) healthyAt + holdMillis else 0L
        val stall = if (stalling(now)) stalledUntil else 0L
        return maxOf(hold, stall)
    }

    private fun always(secondFree: Boolean) = mode == DualPathMode.ALWAYS && (!budgetSpent || secondFree)

    private fun holding(now: Long) = healthyAt > 0L && now - healthyAt < holdMillis

    private fun stalling(now: Long) = now < stalledUntil
}

/** How long a session has held the second link: what the radio paid, said beside the bytes. */
class HoldClock(private val now: () -> Long) {
    private var since = 0L
    private var total = 0L

    fun held() {
        if (since == 0L) since = now()
    }

    fun released() {
        if (since == 0L) return
        total += now() - since
        since = 0L
    }

    fun reset() {
        since = 0L
        total = 0L
    }

    fun millis(): Long = total + if (since == 0L) 0L else now() - since
}

private const val LINK_SIZE_PREFIX = "dualPath.linkMtu."
private const val LINK_SIZE_AT = ".at"

/**
 * Read only while no link of the kind is up to be heard: a new SIM or Wi-Fi of the same kind may be
 * smaller, and a day bounds how long that goes unseen.
 */
const val LINK_SIZE_TRUST = 24 * 60 * 60 * 1000L

/**
 * Per transport: the other link is cellular on Wi-Fi and Wi-Fi on cellular, and a size built for
 * one drops every full packet on the other. The newest wins. A size older than [trustMillis], or
 * written before sizes carried their time, is no size and the link is asked again.
 */
class LinkSizes(
    private val read: (String) -> Int,
    private val write: (String, Int) -> Unit,
    private val readAt: (String) -> Long,
    private val writeAt: (String, Long) -> Unit,
    private val now: () -> Long = System::currentTimeMillis,
    private val trustMillis: Long = LINK_SIZE_TRUST
) {
    fun of(transport: NetworkTransport): Int {
        val key = keyFor(transport)
        val at = readAt(key + LINK_SIZE_AT)
        return if (at > 0L && now() - at in 0 until trustMillis) read(key) else 0
    }

    fun remember(transport: NetworkTransport, mtu: Int) {
        if (mtu <= 0) return
        val key = keyFor(transport)
        write(key, mtu)
        writeAt(key + LINK_SIZE_AT, now())
    }

    private fun keyFor(transport: NetworkTransport) = LINK_SIZE_PREFIX + transport.name
}

/** Among links already up, the cheapest to hold: a cable costs no radio, Wi-Fi no tariff. */
private val UP_LINK_PREFERENCE = listOf(NetworkTransport.ETHERNET, NetworkTransport.WIFI, NetworkTransport.CELLULAR)

/**
 * A link of another kind already [up] first, otherwise cellular, or Wi-Fi from cellular, since a
 * request for a cable nobody plugged in would wait for the whole session.
 */
fun alternativeTransport(primary: NetworkTransport?, up: Set<NetworkTransport>): NetworkTransport =
    UP_LINK_PREFERENCE.firstOrNull { it != primary && it in up }
        ?: if (primary == NetworkTransport.CELLULAR) NetworkTransport.WIFI else NetworkTransport.CELLULAR
