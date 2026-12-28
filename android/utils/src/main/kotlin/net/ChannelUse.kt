package io.verqis.client.util

/**
 * Why a second channel is or is not carrying the session, as the screen names it. [OFFERED] is
 * the service's last word: only the engine knows whether the link went in or the session has
 * no room for it.
 */
enum class SecondChannelState(val wire: String) {
    OFF("off"),
    WAITING("waiting"),
    BLOCKED("blocked"),
    TOO_SMALL("tooSmall"),
    OFFERED("offered"),
    USING("using"),
    NO_ROOM("noRoom"),

    /** The system refused the link on every retry, only a new link tries again. */
    REFUSED("refused"),

    /** The metered budget of the session is spent, and the link waits for a failing first one. */
    BUDGET("budget"),

    /** The link's network has no route to the server's family: IPv4 here, IPv6 below. */
    NO_PATH_IPV4("noPathIpv4"),
    NO_PATH_IPV6("noPathIpv6");

    /** The service's half: a link let go for the budget says so rather than nothing. */
    fun underBudget(spent: Boolean): SecondChannelState = if (spent && this == OFF) BUDGET else this

    /**
     * The engine's half: [OFFERED] becomes what the engine made of it. [noPathTo] is the family,
     * 4 or 6, the attached link's sends found no route over, 0 while they go out.
     */
    fun asCarried(
        attached: Boolean,
        room: Boolean,
        refused: Boolean = false,
        noPathTo: Int = 0
    ): SecondChannelState = when {
        this != OFFERED -> this
        attached && noPathTo == 4 -> NO_PATH_IPV4
        attached && noPathTo == 6 -> NO_PATH_IPV6
        attached -> USING
        !room -> NO_ROOM
        refused -> REFUSED
        else -> WAITING
    }
}

/**
 * Which link the session was handed, so word about any other link leaves it alone: a loss of
 * link A after link B was chosen must not take B away. [channel] zero means none.
 */
class ChannelUse {
    var channel: Long = 0L
        private set(value) {
            if (value != field) bound = false
            field = value
        }

    /** The engine's word is about the link it was handed, so a new one starts unconfirmed. */
    private var bound = false

    /** The link the engine has bound, 0 while it is only offered: a bind can be refused. */
    val carried: Long
        get() = if (bound) channel else 0L

    var state: SecondChannelState = SecondChannelState.OFF
        private set

    /**
     * The server's family a link of this session was found without a route to. Learned from the
     * engine, which alone knows the address it sends to, and kept for the session.
     */
    private var serverFamily: Int = 0

    /** Moved by [peerChanged]: a poll read before it speaks of the server the session left. */
    var peer: Int = 0
        private set

    /**
     * [engineState] is the wire state from the engine's latest statistics about the link it held then,
     * [link]. A poll read under an earlier link or [peer] says nothing of the current one. A link with no
     * route to the server is let go. Returns the channel to hand the session, null for no change.
     */
    fun engineSaid(engineState: String, link: Long, peer: Int = this.peer): Long? {
        if (peer != this.peer) return null
        if (channel == 0L || link != channel) {
            bound = false
            return null
        }
        val noPath = when (engineState) {
            SecondChannelState.NO_PATH_IPV4.wire -> 4
            SecondChannelState.NO_PATH_IPV6.wire -> 6
            else -> 0
        }
        if (noPath == 0) {
            bound = engineState == SecondChannelState.USING.wire
            return null
        }
        serverFamily = noPath
        state = noPathState(noPath)
        return release()
    }

    fun held() {
        if (state == SecondChannelState.OFF) state = SecondChannelState.WAITING
    }

    /**
     * The channel to hand the session, null for no change. [families] is what the link's own
     * properties say it reaches, read against the family the server was found to need.
     */
    fun available(link: Long, fits: Boolean, families: LinkFamilies = LinkFamilies.ANY): Long? {
        if (!fits || !families.reaches(serverFamily)) {
            if (channel != 0L && channel != link) return null
            state = if (fits) noPathState(serverFamily) else SecondChannelState.TOO_SMALL
            return release()
        }
        channel = link
        state = SecondChannelState.OFFERED
        return link
    }

    fun lost(link: Long, blocked: Boolean): Long? {
        if (channel != 0L && channel != link) return null
        state = if (blocked) SecondChannelState.BLOCKED else SecondChannelState.WAITING
        return release()
    }

    /** The request moved to another kind of link: the old one is let go without a word from it. */
    fun moved(): Long? {
        state = SecondChannelState.WAITING
        return release()
    }

    /** The session took a config whose server may sit in another family: what was learned of the old one is dropped. */
    fun peerChanged() {
        peer++
        serverFamily = 0
        if (state == SecondChannelState.NO_PATH_IPV4 || state == SecondChannelState.NO_PATH_IPV6) {
            state = SecondChannelState.WAITING
        }
    }

    fun dropped() {
        channel = 0L
        serverFamily = 0
        state = SecondChannelState.OFF
    }

    /** The session cannot take a link, so none is asked for. */
    fun noRoom() {
        channel = 0L
        serverFamily = 0
        state = SecondChannelState.NO_ROOM
    }

    private fun release(): Long? {
        if (channel == 0L) return null
        channel = 0L
        return 0L
    }
}

private fun noPathState(family: Int): SecondChannelState =
    if (family == 6) SecondChannelState.NO_PATH_IPV6 else SecondChannelState.NO_PATH_IPV4

/**
 * The families a link's properties say it carries. IPv4 counts through a NAT64 prefix too: the
 * system runs its 464XLAT translator on such a network, and a socket sends IPv4 as usual.
 */
data class LinkFamilies(val ipv4: Boolean, val ipv6: Boolean) {
    /** [family] 0 is a server whose family is not known yet, which any link may try. */
    fun reaches(family: Int): Boolean = when (family) {
        4 -> ipv4
        6 -> ipv6
        else -> true
    }

    companion object {
        val ANY = LinkFamilies(ipv4 = true, ipv6 = true)
    }
}
