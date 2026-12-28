package io.verqis.client.service

import io.verqis.client.util.Log
import org.json.JSONException
import org.json.JSONObject

private const val TAG = "LetThrough"

/** As long as the pause the screen gives a blocked app. */
const val LET_THROUGH_MILLIS = 15 * 60_000L

/**
 * Blocked apps the service let through from its notice, to the wall-clock milliseconds each pause ends at.
 * The client's settings own pauses. One given here is the service's until the client has taken it
 * and the next config carries it. Main thread only.
 */
internal class LetThrough(
    private val read: () -> String,
    private val write: (String) -> Unit,
    private val now: () -> Long = System::currentTimeMillis,
) {
    /** Not taken by the client yet, and written down so a new process still lets them through. */
    private var given: Map<String, Long> = parse(read())

    /** Taken by the client, kept until a config carries them. */
    private var taken: Map<String, Long> = emptyMap()

    /** What the engine lets through besides its config. */
    fun current(): Map<String, Long> = running(taken + given.filter { (app, until) -> until > (taken[app] ?: 0L) })

    /** What the client has still to take. */
    fun untaken(): Map<String, Long> = running(given)

    fun grant(app: String, until: Long) {
        given = running(given) + (app to until)
        save()
    }

    /** The client has these pauses, or later ones, in its settings. */
    fun taken(entries: Map<String, Long>) {
        val moved = given.filter { (app, until) -> (entries[app] ?: return@filter false) >= until }
        if (moved.isEmpty()) return
        given = given - moved.keys
        taken = running(taken) + moved
        save()
    }

    /** A config from the client, which carries the pauses it took or gave them back. */
    fun configTaken() {
        taken = emptyMap()
    }

    private fun running(pauses: Map<String, Long>): Map<String, Long> {
        val at = now()
        return pauses.filterValues { it > at }
    }

    private fun save() = write(JSONObject(running(given)).toString())

    private companion object {
        fun parse(text: String): Map<String, Long> {
            if (text.isBlank()) return emptyMap()
            return try {
                val entries = JSONObject(text)
                entries.keys().asSequence().associateWith { entries.optLong(it) }
            } catch (e: JSONException) {
                Log.w(TAG, "The apps let through do not parse: ${e.javaClass.simpleName}")
                emptyMap()
            }
        }
    }
}
