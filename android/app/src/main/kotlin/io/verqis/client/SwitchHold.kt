package io.verqis.client

import io.verqis.client.util.Log
import java.io.Closeable
import java.io.IOException

private const val TAG = "SwitchHold"

/**
 * The interface a stop leaves standing for the start into another server, so nothing goes past
 * the tunnel in between. A deadline ends only the hold it was set for.
 */
internal class SwitchHold(private val establish: () -> Closeable?) {
    private var held: Closeable? = null
    private var run = 0

    val isHeld: Boolean
        get() = held != null

    /** The run for a deadline to end, or null when nothing could be raised. A standing hold is kept. */
    fun hold(): Int? {
        if (held == null) held = establish() ?: return null
        return ++run
    }

    fun expire(run: Int): Boolean = run == this.run && release()

    fun release(): Boolean {
        val holding = held ?: return false
        held = null
        run++
        try {
            holding.close()
        } catch (e: IOException) {
            Log.w(TAG, "The holding interface did not close: ${e.message}")
        }
        return true
    }
}
