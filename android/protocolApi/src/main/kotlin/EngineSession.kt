package io.verqis.client.protocol

import java.util.concurrent.atomic.AtomicInteger

/**
 * Counts stops, so a start can tell one that came while it was still resolving or measuring:
 * neither is interrupted by cancelling the coroutine that runs them.
 */
class StopCount {
    private val stops = AtomicInteger()

    /** Taken where a start begins, before anything slow. */
    fun ticket(): Int = stops.get()

    fun stopped() {
        stops.incrementAndGet()
    }

    fun stoppedSince(ticket: Int): Boolean = stops.get() != ticket
}

/**
 * A start blocks until the far end answers. A stop then asks the engine being raised to stop off
 * the gate, and the raise lowers what it built.
 */
class EngineSession<R : Any>(private val stopEngine: (R) -> Unit) {

    val gate = Any()

    private val stops = StopCount()

    @Volatile
    var running: R? = null
        private set

    @Volatile
    private var raising: R? = null

    @Volatile
    private var stopWanted = false

    fun ticket(): Int = stops.ticket()

    fun stoppedSince(ticket: Int): Boolean = stops.stoppedSince(ticket)

    /**
     * [start] runs under [gate]. False when a stop since [ticket] came first or cut the raise
     * short, and then nothing is left up.
     */
    fun raising(created: R, ticket: Int, start: () -> Unit): Boolean {
        if (stops.stoppedSince(ticket)) return false
        stopWanted = false
        raising = created
        try {
            start()
        } finally {
            raising = null
        }
        if (stopWanted || stops.stoppedSince(ticket)) {
            stopEngine(created)
            return false
        }
        running = created
        return true
    }

    /** False when there was nothing running or being raised. */
    fun stop(): Boolean {
        stops.stopped()
        raising?.let { being ->
            stopWanted = true
            stopEngine(being)
            synchronized(gate) { if (running === being) running = null }
            return true
        }
        return lower()
    }

    fun lower(): Boolean = synchronized(gate) {
        val stopping = running ?: return false
        running = null
        stopEngine(stopping)
        true
    }
}
