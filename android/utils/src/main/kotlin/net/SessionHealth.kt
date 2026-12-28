package io.verqis.client.util

/**
 * Bytes sent since the last one arrived, and time passed. Volume matters more than time:
 * idle keepalives never reach it, while anything somebody waits for does in a fraction of a second.
 */
const val STALL_BYTES = 32L * 1024
const val STALL_MILLIS = 10_000L

/** The floor is a session near a stall, the ceiling is a phone in a pocket all night. */
const val STALL_LOOK_FLOOR_MILLIS = 5_000L
const val STALL_LOOK_CEILING_MILLIS = 30_000L

/** Kilobytes leaving while what arrives stands still. Pure, so the thresholds are testable. */
class StallWatch(
    private val bytes: Long = STALL_BYTES,
    private val millis: Long = STALL_MILLIS,
    private val floorMillis: Long = STALL_LOOK_FLOOR_MILLIS,
    private val ceilingMillis: Long = STALL_LOOK_CEILING_MILLIS
) {
    private var received = -1L
    private var sentWhenReceived = 0L
    private var receivedAt = 0L

    private var sentWhenLookedAt = -1L
    private var lookedAt = 0L
    private var wait = floorMillis

    /**
     * The volume left to a stall divided by the send rate, clamped to floor and ceiling so an idle
     * phone does not wake every few seconds all night.
     */
    val lookAgainIn: Long get() = wait

    fun forget() {
        received = -1L
        sentWhenLookedAt = -1L
        lookedAt = 0L
        wait = floorMillis
    }

    fun stalled(now: Long, received: Long, sent: Long, handshake: Long): Boolean {
        val answer = judge(now, received, sent, handshake)
        pace(now, sent)
        return answer
    }

    private fun judge(now: Long, received: Long, sent: Long, handshake: Long): Boolean {
        // Still coming up, something else gives up on that.
        if (handshake <= 0L) {
            mark(now, received, sent)
            return false
        }
        // Not «grew»: a session raised again on a new socket starts its counters over.
        if (received != this.received) {
            mark(now, received, sent)
            return false
        }
        return sent - sentWhenReceived >= bytes && now - receivedAt >= millis
    }

    /** Read after [judge]: anything arriving puts the whole threshold back. */
    private fun pace(now: Long, sent: Long) {
        val since = now - lookedAt
        val moved = sent - sentWhenLookedAt
        val first = sentWhenLookedAt < 0L
        lookedAt = now
        sentWhenLookedAt = sent

        if (first || since <= 0L || moved < 0L) {
            wait = floorMillis
            return
        }
        val remaining = bytes - (sent - sentWhenReceived)
        if (remaining <= 0L) {
            wait = floorMillis
            return
        }
        if (moved == 0L) {
            wait = ceilingMillis
            return
        }
        val until = remaining * since / moved
        wait = until.coerceIn(floorMillis, ceilingMillis)
    }

    private fun mark(now: Long, received: Long, sent: Long) {
        this.received = received
        sentWhenReceived = sent
        receivedAt = now
    }
}

/**
 * The handshake the watches are given for an engine that reports none: up from the start and
 * never renewed, so only bytes coming back count as an answer.
 */
const val SESSION_UP_WITHOUT_HANDSHAKE = 1L

const val UNHEARD_BYTES = 1024L

/** Never shorter: past the engine's own new handshake, so the ladder starts where it gave up. */
const val UNHEARD_MILLIS = 60_000L

/**
 * Plaintext handed to the engine and nothing arriving at all, which [StallWatch] cannot see as it reads
 * what the engine sent. A live far end answers any data with a keepalive within its timeout, so twice
 * that with nothing back means nobody is answering.
 */
class UnheardWatch(
    private val bytes: Long = UNHEARD_BYTES,
    private val floorMillis: Long = UNHEARD_MILLIS
) {
    private var received = -1L
    private var offeredWhenReceived = 0L

    // Counted from the first look that saw something offered, not from the last arrival.
    private var asked = false
    private var askedAt = 0L

    fun forget() {
        received = -1L
        asked = false
    }

    fun unheard(
        now: Long,
        received: Long,
        offered: Long,
        handshake: Long,
        answerWithinMillis: Long
    ): Boolean {
        // A new session starts the plaintext count over.
        if (handshake <= 0L || received != this.received || offered < offeredWhenReceived) {
            this.received = received
            offeredWhenReceived = offered
            asked = false
            return false
        }
        if (offered == offeredWhenReceived) return false
        if (!asked) {
            asked = true
            askedAt = now
            return false
        }
        val millis = maxOf(floorMillis, answerWithinMillis * 2)
        return offered - offeredWhenReceived >= bytes && now - askedAt >= millis
    }
}

const val STARVED_WINDOW_MILLIS = 180_000L

/** How long an ask may wait before the wait counts. */
const val STARVED_GRACE_MILLIS = 3_000L

/** In percent of the window, apart so a share near one does not flap. */
const val STARVED_SHARE = 50
const val SERVED_SHARE = 25

/** Keeps a background app's long poll from reading as demand. */
const val STARVED_BYTES = 16L * 1024

/**
 * A server answering in scraps clears the other watches with every scrap: under partial DPI one
 * gave 40 KB back for 234 KB in eleven minutes. This judges the share of the last minutes spent
 * waiting on an answer instead. The service's `starvation`.
 */
class StarvedWatch(
    private val windowMillis: Long = STARVED_WINDOW_MILLIS,
    private val graceMillis: Long = STARVED_GRACE_MILLIS,
    private val bytes: Long = STARVED_BYTES,
    private val floorMillis: Long = STALL_LOOK_FLOOR_MILLIS
) {
    private class Span(val start: Long, val late: Long, val asked: Long)

    private var seen = false
    private var sent = 0L
    private var received = 0L
    private var seenAt = 0L
    private var since = 0L

    // Separate from [owedSince]: the boot clock starts at zero, and zero is a moment.
    private var owed = false
    private var owedSince = 0L
    private var asking = false
    private val spans = ArrayDeque<Span>()

    var starving = false
        private set

    /** A whole window seen and well answered: what clears a verdict of starving. */
    var served = false
        private set

    /** An answer landing between two looks hides the wait before it, so asking is looked at closely. */
    val lookAgainIn: Long? get() = if (asking) floorMillis else null

    fun forget() {
        seen = false
        owed = false
        asking = false
        spans.clear()
        starving = false
        served = false
    }

    fun starved(now: Long, received: Long, sent: Long): Boolean {
        // An ask made before an unwatched gap has no known age.
        if (!seen || now - seenAt > windowMillis) {
            forget()
            seen = true
            since = now
            take(now, received, sent)
            return false
        }
        // Counters that start over leave the minutes behind them standing.
        if (sent < this.sent || received < this.received) {
            take(now, received, sent)
            return starving
        }
        val answered = received != this.received
        val asked = sent - this.sent
        asking = asked > 0
        if (answered) {
            owed = false
        } else if (asked > 0 && !owed) {
            owed = true
            owedSince = seenAt
        }
        val late = if (owed) maxOf(0L, now - maxOf(seenAt, owedSince + graceMillis)) else 0L
        spans.addLast(Span(seenAt, late, asked))
        take(now, received, sent)

        while (spans.isNotEmpty() && spans.first().start < now - windowMillis) spans.removeFirst()
        val covered = now - (spans.firstOrNull()?.start ?: now)
        if (now - since < windowMillis || covered <= 0L) return starving

        val share = 100 * spans.sumOf { it.late } / covered
        val demand = spans.sumOf { it.asked }
        if (share >= STARVED_SHARE && demand >= bytes) {
            starving = true
        } else if (share < SERVED_SHARE) {
            starving = false
        }
        served = share < SERVED_SHARE
        return starving
    }

    private fun take(now: Long, received: Long, sent: Long) {
        this.received = received
        this.sent = sent
        seenAt = now
    }
}

/** In the order taken, each costs more than the one before. */
enum class RecoveryStep {
    NONE,

    WAKE,

    RAISE,

    RECONNECT
}

const val RECOVERY_STEP_MILLIS = 15_000L

/**
 * A dead server answers none of the steps and cannot be told apart from a dead session. Without this
 * hold a phone that lost its server rebuilds its tunnel every quarter minute.
 */
const val RECOVERY_HOLD_MILLIS = 120_000L

/**
 * Two ways in: a session forgotten by the far end shows as bytes leaving and nothing arriving,
 * a device that moved shows nothing until somebody uses the tunnel.
 */
class SessionRecovery(
    private val stepMillis: Long = RECOVERY_STEP_MILLIS,
    private val holdMillis: Long = RECOVERY_HOLD_MILLIS
) {
    private var rung = 0
    private var linkCarrying = true

    // From Doze until the screen comes on, as a maintenance window is too short for a reconnect to finish.
    private var asleep = false

    /** A move met asleep: the socket stays on the network that left until the device may act again. */
    private var raiseOwed = false

    // Separate from [actedAt]: the boot clock starts at zero, and zero is a moment.
    private var acted = false
    private var actedAt = 0L
    private var waitFor = 0L

    // Read after the step: restarting the XRay core starts the counters over.
    private var marked = false
    private var handshakeWhenActed = 0L
    private var receivedWhenActed = 0L

    fun carrying() {
        rung = 0
        acted = false
    }

    /** A new session binds its own sockets, so a move owed to the old one is void. */
    fun sessionUp() {
        carrying()
        raiseOwed = false
    }

    /** A step over a dead link is a rung wasted, the ladder restarts once it carries. */
    fun linkDown() {
        linkCarrying = false
        carrying()
    }

    fun linkUp() {
        linkCarrying = true
    }

    /** Only [RecoveryStep.WAKE] is taken while asleep, and no rung is spent on the others. */
    fun sleeping() {
        asleep = true
    }

    /** Waking gives the whole ladder back. */
    fun woke() {
        asleep = false
        carrying()
    }

    fun stalled(now: Long): RecoveryStep {
        if (!linkCarrying) return RecoveryStep.NONE
        if (acted && now - actedAt < waitFor) return RecoveryStep.NONE
        return take(now)
    }

    /**
     * Starts at [RecoveryStep.RAISE]: the socket is stale, the keys are not. Ignores the wait,
     * so each event of arriving somewhere takes the next rung instead of being dropped.
     */
    fun moved(now: Long): RecoveryStep {
        // Settled means validated, and the system says so before the health is heard.
        linkCarrying = true
        if (asleep) {
            raiseOwed = true
            return RecoveryStep.NONE
        }
        if (!acted) rung = ladder.indexOf(RecoveryStep.RAISE)
        return take(now)
    }

    /** The move met asleep, once the device may act again, as the end of an idle leaves it asleep. */
    fun owed(now: Long): RecoveryStep {
        if (!raiseOwed || !linkCarrying) return RecoveryStep.NONE
        raiseOwed = false
        rung = ladder.indexOf(RecoveryStep.RAISE) + 1
        acted = true
        actedAt = now
        marked = false
        waitFor = stepMillis
        return RecoveryStep.RAISE
    }

    /** Asked on every cadence: a device that moved is usually in a pocket. */
    fun unanswered(now: Long, received: Long, handshake: Long): RecoveryStep {
        if (!acted || !linkCarrying) return RecoveryStep.NONE
        if (!marked) {
            mark(received, handshake)
            return RecoveryStep.NONE
        }
        if (handshake > handshakeWhenActed || received != receivedWhenActed) {
            carrying()
            return RecoveryStep.NONE
        }
        if (now - actedAt < waitFor) return RecoveryStep.NONE
        return take(now)
    }

    private fun take(now: Long): RecoveryStep {
        val step = ladder[rung]
        if (asleep && step != RecoveryStep.WAKE) return RecoveryStep.NONE
        rung = (rung + 1) % ladder.size
        acted = true
        actedAt = now
        marked = false
        waitFor = if (rung == 0) holdMillis else stepMillis
        return step
    }

    private fun mark(received: Long, handshake: Long) {
        marked = true
        receivedWhenActed = received
        handshakeWhenActed = handshake
    }

    private companion object {
        val ladder = listOf(RecoveryStep.WAKE, RecoveryStep.RAISE, RecoveryStep.RECONNECT)
    }
}

/**
 * Whether a session the ladder reconnected has said anything since. A watch firing again over
 * one that has not is a server that is gone, not a socket gone stale, and the app may hold another.
 */
class SilenceAfterReconnect {
    private var awaiting = false
    private var receivedAfter = -1L

    // Every scrap moves the counter, so a starving server is judged by [served] alone.
    private var starvedAfter = false
    private var byStarvation = false

    var unanswered = false
        private set

    fun reconnected() {
        awaiting = true
        receivedAfter = -1L
        starvedAfter = true
    }

    /** The first sample after the reconnect is where the counter stands, any move from it is an answer. */
    fun sample(received: Long) {
        if (!awaiting) return
        if (receivedAfter < 0) {
            receivedAfter = received
        } else if (received != receivedAfter) {
            awaiting = false
            if (!byStarvation) unanswered = false
        }
    }

    /** True when this one turned it unanswered. */
    fun heardNothing(): Boolean {
        if (!awaiting || unanswered) return false
        unanswered = true
        return true
    }

    /** True when this one turned it unanswered. */
    fun starvedAgain(): Boolean {
        if (!starvedAfter || unanswered) return false
        unanswered = true
        byStarvation = true
        return true
    }

    fun served() {
        starvedAfter = false
        if (!byStarvation) return
        byStarvation = false
        unanswered = false
    }

    /** True when it was unanswered, which the client has to hear taken back. */
    fun forget(): Boolean {
        val told = unanswered
        awaiting = false
        receivedAfter = -1L
        starvedAfter = false
        byStarvation = false
        unanswered = false
        return told
    }
}

/**
 * The engine's `REKEY_ATTEMPT_TIME` of ninety seconds plus room for the rest of the chain,
 * none of which is bounded on its own.
 */
const val RAISE_LIMIT_MILLIS = 120_000L

/** A probe with no answer times out in about ten seconds, with a fallback address two of those. */
const val RAISE_CHECK_MILLIS = 20_000L

enum class RaiseStep {
    NONE,

    /**
     * A validated network is not probed again on its own, so a router that lost its uplink
     * would read as a session that will not come up.
     */
    CHECK_LINK,

    AGAIN,

    GIVE_UP
}

/**
 * Only a session that came up clears the count of attempts: a count reset by the shutdown
 * the first attempt asked for never reaches two.
 */
class RaiseWatch(
    private val limitMillis: Long = RAISE_LIMIT_MILLIS,
    private val checkMillis: Long = RAISE_CHECK_MILLIS
) {
    private var running = false
    private var startedAt = 0L
    private var tried = 0
    private var checked = false
    private var checkedAt = 0L
    private var linkCarrying = true

    fun started(now: Long) {
        running = true
        startedAt = now
        checked = false
    }

    fun carrying() {
        running = false
        tried = 0
    }

    fun stopped() {
        running = false
    }

    /** Time stands still: giving up here would drop the tunnel just as the network returns. */
    fun linkDown() {
        linkCarrying = false
    }

    /** A whole new window: the engine's own timers were spent on the dead link. */
    fun linkUp(now: Long) {
        if (linkCarrying) return
        linkCarrying = true
        startedAt = now
        checked = false
    }

    /**
     * The first overrun raises from scratch, the second gives up. Each first waits for a
     * check of [linkHeld], where there is one, and a dead link stops the time.
     */
    fun overdue(now: Long, linkHeld: Boolean): RaiseStep {
        if (!running || !linkCarrying || now - startedAt < limitMillis) return RaiseStep.NONE
        if (!checked && linkHeld) {
            checked = true
            checkedAt = now
            return RaiseStep.CHECK_LINK
        }
        if (checked && now - checkedAt < checkMillis) return RaiseStep.NONE
        running = false
        if (tried > 0) return RaiseStep.GIVE_UP
        tried++
        return RaiseStep.AGAIN
    }
}
