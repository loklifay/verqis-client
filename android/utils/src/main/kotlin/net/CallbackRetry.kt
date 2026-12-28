package io.verqis.client.util

import android.os.Handler

private const val RETRY_FIRST_MILLIS = 1_000L
private const val RETRY_MOST_MILLIS = 60_000L

/** A refusal is usually the per-app limit on callbacks, which frees up as others are let go. */
fun registrationRetryDelay(attempt: Int): Long =
    (RETRY_FIRST_MILLIS shl attempt.coerceIn(0, 6)).coerceAtMost(RETRY_MOST_MILLIS)

/**
 * A callback the system may refuse: [register] says whether it was taken, and a refusal is asked
 * again by itself, ever more slowly, until [cancel]. Main thread only.
 */
internal class CallbackRetry(private val handler: Handler, private val register: () -> Boolean) {
    private var attempt = 0
    private val again = Runnable(::tryNow)

    var waiting = false
        private set

    fun start() {
        cancel()
        tryNow()
    }

    fun cancel() {
        handler.removeCallbacks(again)
        waiting = false
        attempt = 0
    }

    private fun tryNow() {
        waiting = !register()
        if (waiting) handler.postDelayed(again, registrationRetryDelay(attempt++))
    }
}
