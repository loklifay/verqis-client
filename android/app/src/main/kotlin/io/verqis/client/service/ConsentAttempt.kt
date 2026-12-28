package io.verqis.client.service

import android.content.Context
import androidx.core.content.edit
import kotlin.random.Random

private const val KEY = "attempt"
private const val ACCEPTED = "accepted"

/**
 * The consent a service asked for and still wants, on disk: an idle service stops itself while the
 * dialog is up, and the answer starts a new one. Read and written by that service's process alone.
 */
internal class ConsentAttempt(context: Context, owner: ServiceOwner) {
    private val prefs = context.getSharedPreferences("consent_${owner.name.lowercase()}", Context.MODE_PRIVATE)

    fun ask(): Long = Random.nextLong(1L, Long.MAX_VALUE).also {
        prefs.edit {
            putLong(KEY, it)
            remove(ACCEPTED)
        }
    }

    /** Whether [attempt] is still wanted: once, and again only as the system redelivers the accepted start. */
    fun take(attempt: Long, redelivered: Boolean): Boolean {
        if (prefs.getLong(KEY, 0L) == attempt) {
            prefs.edit {
                remove(KEY)
                putLong(ACCEPTED, attempt)
            }
            return true
        }
        return redelivered && prefs.getLong(ACCEPTED, 0L) == attempt
    }

    fun forget() {
        prefs.edit {
            remove(KEY)
            remove(ACCEPTED)
        }
    }
}
