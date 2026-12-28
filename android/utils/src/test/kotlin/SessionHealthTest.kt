package io.verqis.client.util

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** WireGuard has no acknowledgements, so two counters and a handshake are all there is. */
class StallWatchTest {

    private val bytes = 32L * 1024
    private val millis = 10_000L
    private val floor = 5_000L
    private val ceiling = 30_000L

    private fun watch() = StallWatch(bytes, millis, floor, ceiling)

    @Test
    fun `bytes leaving while nothing arrives is a stall`() {
        val watch = watch()

        assertFalse(watch.stalled(0L, received = 1_000, sent = 1_000, handshake = 5))
        assertTrue(watch.stalled(millis, received = 1_000, sent = 1_000 + bytes, handshake = 5))
    }

    @Test
    fun `a session that is merely idle is not stalled`() {
        val watch = watch()

        watch.stalled(0L, received = 1_000, sent = 1_000, handshake = 5)

        assertFalse(watch.stalled(millis * 10, received = 1_000, sent = 1_400, handshake = 5))
    }

    @Test
    fun `enough bytes too soon is not a stall`() {
        val watch = watch()

        watch.stalled(0L, received = 1_000, sent = 1_000, handshake = 5)

        assertFalse(
            watch.stalled(millis - 1, received = 1_000, sent = 1_000 + bytes, handshake = 5)
        )
    }

    @Test
    fun `anything arriving ends the stall`() {
        val watch = watch()

        watch.stalled(0L, received = 1_000, sent = 1_000, handshake = 5)
        assertTrue(watch.stalled(millis, received = 1_000, sent = 1_000 + bytes, handshake = 5))

        assertFalse(
            watch.stalled(millis + 1, received = 1_100, sent = 1_000 + bytes, handshake = 5)
        )
    }

    @Test
    fun `counters that started over are not a stall`() {
        val watch = watch()

        watch.stalled(0L, received = 900_000, sent = 900_000, handshake = 5)

        assertFalse(watch.stalled(millis, received = 0, sent = 0, handshake = 5))
        assertFalse(watch.stalled(millis * 2, received = 500, sent = bytes, handshake = 5))
    }

    @Test
    fun `a session that never handshook is not stalled`() {
        val watch = watch()

        watch.stalled(0L, received = 0, sent = 0, handshake = 0)

        assertFalse(watch.stalled(millis * 10, received = 0, sent = bytes * 10, handshake = 0))
    }

    @Test
    fun `forgetting starts the watch over`() {
        val watch = watch()

        watch.stalled(0L, received = 1_000, sent = 1_000, handshake = 5)
        watch.forget()

        assertFalse(watch.stalled(millis, received = 1_000, sent = 1_000 + bytes, handshake = 5))
    }

    @Test
    fun `the first look is as close as the cadence goes`() {
        assertEquals(floor, watch().lookAgainIn)
    }

    @Test
    fun `a session pushing kilobytes at a wall is looked at closely`() {
        val watch = watch()

        watch.stalled(0L, received = 1_000, sent = 0, handshake = 5)
        watch.stalled(floor, received = 1_000, sent = 10_000_000, handshake = 5)

        assertEquals(floor, watch.lookAgainIn)
    }

    @Test
    fun `a session sending only keepalives is left alone`() {
        val watch = watch()

        watch.stalled(0L, received = 1_000, sent = 1_000, handshake = 5)
        watch.stalled(floor, received = 1_000, sent = 1_032, handshake = 5)

        assertEquals(ceiling, watch.lookAgainIn)
    }

    @Test
    fun `a session between the two is looked at when it could have got there`() {
        val watch = watch()

        watch.stalled(0L, received = 1_000, sent = 0, handshake = 5)
        watch.stalled(floor, received = 1_000, sent = bytes / 4, handshake = 5)

        assertEquals(floor * 3, watch.lookAgainIn)
    }

    @Test
    fun `anything arriving stretches the cadence again`() {
        val watch = watch()

        watch.stalled(0L, received = 1_000, sent = 0, handshake = 5)
        watch.stalled(floor, received = 1_000, sent = bytes, handshake = 5)
        assertEquals(floor, watch.lookAgainIn)

        watch.stalled(floor * 2, received = 2_000, sent = bytes + 32, handshake = 5)

        assertEquals(ceiling, watch.lookAgainIn)
    }

    @Test
    fun `counters that started over are looked at closely`() {
        val watch = watch()

        watch.stalled(0L, received = 900_000, sent = 900_000, handshake = 5)
        watch.stalled(floor, received = 900_000, sent = 900_032, handshake = 5)
        assertEquals(ceiling, watch.lookAgainIn)

        watch.stalled(floor * 2, received = 0, sent = 0, handshake = 5)

        assertEquals(floor, watch.lookAgainIn)
    }

    @Test
    fun `forgetting puts the cadence back as well`() {
        val watch = watch()

        watch.stalled(0L, received = 1_000, sent = 1_000, handshake = 5)
        watch.stalled(floor, received = 1_000, sent = 1_032, handshake = 5)
        assertEquals(ceiling, watch.lookAgainIn)

        watch.forget()

        assertEquals(floor, watch.lookAgainIn)
    }
}

/** The upstream #3255 shape: the applications keep sending, the engine sends nothing at all. */
class UnheardWatchTest {

    private val bytes = 1024L
    private val floor = 60_000L
    private val answerWithin = 10_000L

    private fun watch() = UnheardWatch(bytes, floor)

    private fun UnheardWatch.look(now: Long, received: Long, offered: Long, handshake: Long = 5) =
        unheard(now, received, offered, handshake, answerWithin)

    @Test
    fun `plaintext handed over and nothing back is unheard`() {
        val watch = watch()

        assertFalse(watch.look(0L, received = 1_000, offered = 0))
        assertFalse(watch.look(5_000L, received = 1_000, offered = bytes))
        assertTrue(watch.look(5_000L + floor, received = 1_000, offered = bytes * 2))
    }

    @Test
    fun `the wait starts at the first offer and not at the last arrival`() {
        val watch = watch()

        watch.look(0L, received = 1_000, offered = 0)
        assertFalse(watch.look(3_600_000L, received = 1_000, offered = bytes))

        assertFalse(watch.look(3_600_000L + floor - 1, received = 1_000, offered = bytes * 2))
    }

    @Test
    fun `anything arriving ends it`() {
        val watch = watch()

        watch.look(0L, received = 1_000, offered = 0)
        watch.look(5_000L, received = 1_000, offered = bytes)
        assertTrue(watch.look(5_000L + floor, received = 1_000, offered = bytes * 2))

        assertFalse(watch.look(5_001L + floor, received = 1_032, offered = bytes * 2))
    }

    @Test
    fun `a trickle under the volume is not unheard`() {
        val watch = watch()

        watch.look(0L, received = 1_000, offered = 0)
        watch.look(5_000L, received = 1_000, offered = 100)

        assertFalse(watch.look(floor * 10, received = 1_000, offered = bytes - 1))
    }

    @Test
    fun `a far end that may answer late is given twice its time`() {
        val watch = watch()
        val late = 45_000L

        watch.unheard(0L, received = 1_000, offered = 0, handshake = 5, answerWithinMillis = late)
        watch.unheard(5_000L, received = 1_000, offered = bytes, handshake = 5, answerWithinMillis = late)

        assertFalse(
            watch.unheard(4_999L + late * 2, 1_000, bytes * 2, handshake = 5, answerWithinMillis = late)
        )
        assertTrue(
            watch.unheard(5_000L + late * 2, 1_000, bytes * 2, handshake = 5, answerWithinMillis = late)
        )
    }

    @Test
    fun `a session that never handshook is not unheard`() {
        val watch = watch()

        watch.look(0L, received = 0, offered = 0, handshake = 0)
        watch.look(5_000L, received = 0, offered = bytes, handshake = 0)

        assertFalse(watch.look(floor * 10, received = 0, offered = bytes * 10, handshake = 0))
    }

    // XRay to a dead server: never answered and never raised again.
    @Test
    fun `a session with no handshake to report is unheard from the start`() {
        val watch = watch()
        val up = SESSION_UP_WITHOUT_HANDSHAKE

        watch.look(0L, received = 0, offered = 0, handshake = up)
        watch.look(5_000L, received = 0, offered = bytes, handshake = up)

        assertTrue(watch.look(5_000L + floor, received = 0, offered = bytes * 2, handshake = up))
    }

    @Test
    fun `a new session starts over`() {
        val watch = watch()

        watch.look(0L, received = 1_000, offered = 500_000)
        watch.look(5_000L, received = 1_000, offered = 500_000 + bytes)

        assertFalse(watch.look(5_000L + floor, received = 1_000, offered = bytes * 2))
    }

    @Test
    fun `an engine that offers nothing is never unheard`() {
        val watch = watch()

        watch.look(0L, received = 1_000, offered = 0)

        assertFalse(watch.look(floor * 10, received = 1_000, offered = 0))
    }

    @Test
    fun `forgetting starts the watch over`() {
        val watch = watch()

        watch.look(0L, received = 1_000, offered = 0)
        watch.look(5_000L, received = 1_000, offered = bytes)
        watch.forget()

        assertFalse(watch.look(5_000L + floor, received = 1_000, offered = bytes * 2))
    }
}

/** Looked at every five seconds, the cadence while asking: the applications keep asking throughout. */
class StarvedWatchTest {

    private val look = 5_000L
    private var sent = 0L
    private var received = 0L

    /** The server answers once every [period] milliseconds, the verdict is of the last look. */
    private fun StarvedWatch.scraps(from: Long, to: Long, period: Long): Boolean {
        var starved = false
        var now = from
        while (now < to) {
            sent += 2_000
            if (now % period == 0L) received += 1_500
            starved = starved(now, received, sent)
            now += look
        }
        return starved
    }

    @Test
    fun `a server answering in scraps is starved`() {
        val watch = StarvedWatch()

        assertFalse(watch.scraps(0L, 175_000L, period = 20_000L))
        assertTrue(watch.scraps(175_000L, 200_000L, period = 20_000L))
    }

    @Test
    fun `a server answering every look is not starved`() {
        assertFalse(StarvedWatch().scraps(0L, 600_000L, period = look))
    }

    @Test
    fun `an idle session is not starved`() {
        val watch = StarvedWatch()

        var starved = false
        for (now in 0L..600_000L step 30_000L) starved = watch.starved(now, received = 100, sent = 200)

        assertFalse(starved)
    }

    @Test
    fun `a long poll under the volume is not starved`() {
        val watch = StarvedWatch()

        var starved = false
        for (now in 0L..600_000L step look) {
            when (now % 30_000L) {
                0L -> sent += 1_000
                25_000L -> received += 2_000
            }
            starved = watch.starved(now, received, sent)
        }

        assertFalse(starved)
    }

    @Test
    fun `starving ends only after a whole window well answered`() {
        val watch = StarvedWatch()
        watch.scraps(0L, 200_000L, period = 20_000L)

        assertTrue(watch.scraps(200_000L, 260_000L, period = look))
        assertFalse(watch.served)
        assertFalse(watch.scraps(260_000L, 400_000L, period = look))
        assertTrue(watch.served)
    }

    @Test
    fun `minutes nobody watched start the window over`() {
        val watch = StarvedWatch()
        watch.starved(0L, received = 100, sent = 0)
        watch.starved(300_000L, received = 100, sent = 0)

        var starved = false
        for (now in 305_000L until 480_000L step look) {
            starved = starved || watch.starved(now, received = 100, sent = STARVED_BYTES)
        }

        assertFalse(starved)
        assertTrue(watch.starved(480_000L, received = 100, sent = STARVED_BYTES))
    }

    @Test
    fun `counters that start over keep the window`() {
        val watch = StarvedWatch()
        watch.scraps(0L, 200_000L, period = 20_000L)
        sent = 0L
        received = 0L

        assertTrue(watch.scraps(200_000L, 205_000L, period = 20_000L))
    }

    @Test
    fun `asking is looked at closely and idling is left to the others`() {
        val watch = StarvedWatch()
        watch.starved(0L, received = 100, sent = 200)

        watch.starved(5_000L, received = 100, sent = 4_000)
        assertEquals(look, watch.lookAgainIn)
        watch.starved(10_000L, received = 100, sent = 4_000)
        assertEquals(null, watch.lookAgainIn)
    }

    @Test
    fun `forgetting starts the watch over`() {
        val watch = StarvedWatch()
        watch.scraps(0L, 200_000L, period = 20_000L)

        watch.forget()

        assertFalse(watch.scraps(200_000L, 375_000L, period = 20_000L))
    }
}

class SessionRecoveryTest {

    private val step = 15_000L
    private val hold = 120_000L

    private val handshake = 1_700_000_000L

    private val received = 4_096L

    private fun recovery() = SessionRecovery(step, hold)

    @Test
    fun `asleep only the cheapest step is taken and no rung is spent`() {
        val recovery = recovery()
        recovery.sleeping()

        assertEquals(RecoveryStep.WAKE, recovery.stalled(0L))
        assertEquals(RecoveryStep.NONE, recovery.stalled(step))
        assertEquals(RecoveryStep.NONE, recovery.stalled(10 * step))
        assertEquals(RecoveryStep.NONE, recovery.moved(11 * step))
    }

    @Test
    fun `a move asleep is owed and paid once the link carries`() {
        val recovery = recovery()
        recovery.sleeping()

        assertEquals(RecoveryStep.NONE, recovery.moved(0L))
        recovery.linkDown()
        assertEquals(RecoveryStep.NONE, recovery.owed(step))
        recovery.linkUp()

        assertEquals(RecoveryStep.RAISE, recovery.owed(2 * step))
        assertEquals(RecoveryStep.NONE, recovery.owed(3 * step))
    }

    @Test
    fun `a new session owes nothing`() {
        val recovery = recovery()
        recovery.sleeping()
        recovery.moved(0L)

        recovery.sessionUp()

        assertEquals(RecoveryStep.NONE, recovery.owed(step))
    }

    @Test
    fun `waking gives the whole ladder back`() {
        val recovery = recovery()
        recovery.stalled(0L)
        recovery.sleeping()
        recovery.stalled(step)

        recovery.woke()

        assertEquals(RecoveryStep.WAKE, recovery.stalled(2 * step))
        assertEquals(RecoveryStep.RAISE, recovery.stalled(3 * step))
    }

    @Test
    fun `the first stall is answered at once and with the cheapest step`() {
        assertEquals(RecoveryStep.WAKE, recovery().stalled(0L))
    }

    @Test
    fun `a step is given its window before the next one`() {
        val recovery = recovery()

        recovery.stalled(0L)

        assertEquals(RecoveryStep.NONE, recovery.stalled(step - 1))
        assertEquals(RecoveryStep.RAISE, recovery.stalled(step))
    }

    @Test
    fun `a session that stays silent climbs the whole ladder`() {
        val recovery = recovery()

        assertEquals(RecoveryStep.WAKE, recovery.stalled(0L))
        assertEquals(RecoveryStep.RAISE, recovery.stalled(step))
        assertEquals(RecoveryStep.RECONNECT, recovery.stalled(step * 2))
    }

    @Test
    fun `the ladder holds off after its last step`() {
        val recovery = recovery()

        recovery.stalled(0L)
        recovery.stalled(step)
        recovery.stalled(step * 2)

        assertEquals(RecoveryStep.NONE, recovery.stalled(step * 2 + hold - 1))
        assertEquals(RecoveryStep.WAKE, recovery.stalled(step * 2 + hold))
    }

    @Test
    fun `something arriving puts the ladder back at the bottom`() {
        val recovery = recovery()

        recovery.stalled(0L)
        recovery.stalled(step)
        recovery.carrying()

        assertEquals(RecoveryStep.WAKE, recovery.stalled(step + 1))
    }

    @Test
    fun `a change of network starts at the new socket`() {
        assertEquals(RecoveryStep.RAISE, recovery().moved(0L))
    }

    /** Arriving somewhere is a series of network events, the first is answered on the leaving link. */
    @Test
    fun `a second change while the first is being waited out takes the next rung`() {
        val recovery = recovery()

        assertEquals(RecoveryStep.RAISE, recovery.moved(0L))

        assertEquals(RecoveryStep.RECONNECT, recovery.moved(step / 2))
    }

    @Test
    fun `a step the far end did not answer is followed by the next one`() {
        val recovery = recovery()

        recovery.moved(0L)
        recovery.unanswered(1L, received, handshake)

        assertEquals(RecoveryStep.NONE, recovery.unanswered(step - 1, received, handshake))
        assertEquals(RecoveryStep.RECONNECT, recovery.unanswered(step, received, handshake))
    }

    /** Restarting the XRay core starts the counters over, which must not read as an answer. */
    @Test
    fun `the first look after a step only takes the reading`() {
        val recovery = recovery()

        recovery.moved(0L)

        assertEquals(RecoveryStep.NONE, recovery.unanswered(step, received = 0, handshake = 0))
        assertEquals(RecoveryStep.RECONNECT, recovery.unanswered(step * 2, 0, handshake = 0))
    }

    @Test
    fun `a handshake newer than the step ends the recovery`() {
        val recovery = recovery()

        recovery.moved(0L)
        recovery.unanswered(1L, received, handshake)

        assertEquals(RecoveryStep.NONE, recovery.unanswered(step, received, handshake + 1))
        assertEquals(RecoveryStep.WAKE, recovery.stalled(step * 2))
    }

    /** XRay has no handshake to show, bytes coming back are its only answer. */
    @Test
    fun `bytes coming back are an answer where there is no handshake`() {
        val recovery = recovery()

        recovery.moved(0L)
        recovery.unanswered(1L, received = 0, handshake = 0)

        assertEquals(RecoveryStep.NONE, recovery.unanswered(step, 512, handshake = 0))
        assertEquals(RecoveryStep.WAKE, recovery.stalled(step * 2))
    }

    @Test
    fun `a session nothing was done to is not waiting for an answer`() {
        assertEquals(RecoveryStep.NONE, recovery().unanswered(step * 10, received, handshake))
    }

    @Test
    fun `no step is taken over a link that carries nothing`() {
        val recovery = recovery()

        recovery.linkDown()

        assertEquals(RecoveryStep.NONE, recovery.stalled(0L))
        assertEquals(RecoveryStep.NONE, recovery.stalled(hold * 10))
    }

    @Test
    fun `a link that carries again starts the ladder from the bottom`() {
        val recovery = recovery()

        recovery.stalled(0L)
        recovery.stalled(step)
        recovery.linkDown()
        recovery.linkUp()

        assertEquals(RecoveryStep.WAKE, recovery.stalled(step * 2))
    }

    @Test
    fun `a step is not reckoned unanswered while the link carries nothing`() {
        val recovery = recovery()

        recovery.moved(0L)
        recovery.unanswered(1L, received, handshake)
        recovery.linkDown()

        assertEquals(RecoveryStep.NONE, recovery.unanswered(step * 10, received, handshake))
    }

    /** The system names a validated network before it reports that network carrying. */
    @Test
    fun `a change of network is a link that carries`() {
        val recovery = recovery()

        recovery.linkDown()

        assertEquals(RecoveryStep.RAISE, recovery.moved(0L))
    }
}

class RaiseWatchTest {

    private val limit = 120_000L
    private val check = 20_000L

    private fun watch() = RaiseWatch(limit, check)

    @Test
    fun `a session within its time is left alone`() {
        val watch = watch()

        watch.started(0L)

        assertEquals(RaiseStep.NONE, watch.overdue(limit - 1, linkHeld = false))
    }

    @Test
    fun `a session nobody is raising is not overdue`() {
        assertEquals(RaiseStep.NONE, watch().overdue(limit * 10, linkHeld = false))
    }

    @Test
    fun `the first overrun is answered by raising it from scratch`() {
        val watch = watch()

        watch.started(0L)

        assertEquals(RaiseStep.AGAIN, watch.overdue(limit, linkHeld = false))
    }

    /** Otherwise the count never reaches two and the tunnel is rebuilt every two minutes all night. */
    @Test
    fun `the attempt after that one gives up`() {
        val watch = watch()

        watch.started(0L)
        watch.overdue(limit, linkHeld = false)
        watch.stopped()
        watch.started(limit)

        assertEquals(RaiseStep.GIVE_UP, watch.overdue(limit * 2, linkHeld = false))
    }

    @Test
    fun `a session that came up starts the count over`() {
        val watch = watch()

        watch.started(0L)
        watch.overdue(limit, linkHeld = false)
        watch.carrying()
        watch.started(limit)

        assertEquals(RaiseStep.AGAIN, watch.overdue(limit * 2, linkHeld = false))
    }

    @Test
    fun `an overrun is answered once and not on every look`() {
        val watch = watch()

        watch.started(0L)

        assertEquals(RaiseStep.AGAIN, watch.overdue(limit, linkHeld = false))
        assertEquals(RaiseStep.NONE, watch.overdue(limit + 1, linkHeld = false))
    }

    @Test
    fun `a session over a link that carries nothing is not overdue`() {
        val watch = watch()

        watch.started(0L)
        watch.linkDown()

        assertEquals(RaiseStep.NONE, watch.overdue(limit, linkHeld = false))
        assertEquals(RaiseStep.NONE, watch.overdue(limit * 3, linkHeld = false))
    }

    @Test
    fun `a link that carries again gives the session a whole window`() {
        val watch = watch()

        watch.started(0L)
        watch.linkDown()
        watch.linkUp(limit * 3)

        assertEquals(RaiseStep.NONE, watch.overdue(limit * 4 - 1, linkHeld = false))
        assertEquals(RaiseStep.AGAIN, watch.overdue(limit * 4, linkHeld = false))
    }

    @Test
    fun `an overrun over a held link asks for it to be checked first`() {
        val watch = watch()

        watch.started(0L)

        assertEquals(RaiseStep.CHECK_LINK, watch.overdue(limit, linkHeld = true))
        assertEquals(RaiseStep.NONE, watch.overdue(limit + check - 1, linkHeld = true))
        assertEquals(RaiseStep.AGAIN, watch.overdue(limit + check, linkHeld = true))
    }

    @Test
    fun `a link the check found dead stops the time`() {
        val watch = watch()

        watch.started(0L)
        watch.overdue(limit, linkHeld = true)
        watch.linkDown()

        assertEquals(RaiseStep.NONE, watch.overdue(limit * 3, linkHeld = true))
    }

    @Test
    fun `a link that carries again is checked again at the end of its window`() {
        val watch = watch()

        watch.started(0L)
        watch.overdue(limit, linkHeld = true)
        watch.linkDown()
        watch.linkUp(limit * 2)

        assertEquals(RaiseStep.CHECK_LINK, watch.overdue(limit * 3, linkHeld = true))
    }

    @Test
    fun `the second attempt has its link checked as well`() {
        val watch = watch()

        watch.started(0L)
        watch.overdue(limit, linkHeld = true)
        watch.overdue(limit + check, linkHeld = true)
        watch.stopped()
        watch.started(limit * 2)

        assertEquals(RaiseStep.CHECK_LINK, watch.overdue(limit * 3, linkHeld = true))
        assertEquals(RaiseStep.GIVE_UP, watch.overdue(limit * 3 + check, linkHeld = true))
    }

    @Test
    fun `a link that kept carrying does not move the window`() {
        val watch = watch()

        watch.started(0L)
        watch.linkUp(limit / 2)

        assertEquals(RaiseStep.AGAIN, watch.overdue(limit, linkHeld = false))
    }
}

/** The ladder's last rung reconnects to the same server, staying silent after it is the app's to answer. */
class SilenceAfterReconnectTest {

    @Test
    fun `a watch firing again with nothing back since the reconnect is unanswered`() {
        val silence = SilenceAfterReconnect()
        silence.reconnected()
        silence.sample(received = 0)
        silence.sample(received = 0)

        assertTrue(silence.heardNothing())
        assertTrue(silence.unanswered)
        assertFalse(silence.heardNothing())
    }

    @Test
    fun `anything back after the reconnect clears it`() {
        val silence = SilenceAfterReconnect()
        silence.reconnected()
        silence.sample(received = 0)
        silence.heardNothing()

        silence.sample(received = 512)

        assertFalse(silence.unanswered)
        assertFalse(silence.heardNothing())
    }

    @Test
    fun `without a reconnect a silent watch is the ladder's alone`() {
        val silence = SilenceAfterReconnect()
        silence.sample(received = 0)

        assertFalse(silence.heardNothing())
        assertFalse(silence.unanswered)
    }

    @Test
    fun `starving again after the reconnect is unanswered and scraps do not clear it`() {
        val silence = SilenceAfterReconnect()
        silence.reconnected()
        silence.sample(received = 0)

        assertTrue(silence.starvedAgain())
        silence.sample(received = 1_500)

        assertTrue(silence.unanswered)
        assertFalse(silence.starvedAgain())
    }

    @Test
    fun `a window well answered clears starving`() {
        val silence = SilenceAfterReconnect()
        silence.reconnected()
        silence.starvedAgain()

        silence.served()

        assertFalse(silence.unanswered)
        assertFalse(silence.starvedAgain())
    }

    @Test
    fun `a window well answered leaves silence to an answer`() {
        val silence = SilenceAfterReconnect()
        silence.reconnected()
        silence.sample(received = 0)
        silence.heardNothing()

        silence.served()

        assertTrue(silence.unanswered)
    }

    @Test
    fun `forgetting says whether the app was told it unanswered`() {
        val silence = SilenceAfterReconnect()
        silence.reconnected()
        silence.sample(received = 0)

        assertFalse(silence.forget())

        silence.reconnected()
        silence.sample(received = 0)
        silence.heardNothing()

        assertTrue(silence.forget())
        assertFalse(silence.unanswered)
        assertFalse(silence.heardNothing())
    }

    @Test
    fun `without a reconnect starving is the ladder's alone`() {
        val silence = SilenceAfterReconnect()

        assertFalse(silence.starvedAgain())
        assertFalse(silence.unanswered)
    }

    @Test
    fun `a new session forgets it`() {
        val silence = SilenceAfterReconnect()
        silence.reconnected()
        silence.sample(received = 0)
        silence.heardNothing()

        silence.forget()

        assertFalse(silence.unanswered)
        assertFalse(silence.heardNothing())
    }
}
