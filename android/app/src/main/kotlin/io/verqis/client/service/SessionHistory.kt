package io.verqis.client.service

import android.os.SystemClock
import io.verqis.client.protocol.ErrorCode
import io.verqis.client.protocol.FailureStage
import io.verqis.client.protocol.SessionStep
import io.verqis.client.util.Log
import java.util.EnumMap
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

private const val TAG = "SessionHistory"

/** Why a session went down, in the words the desktop service uses too. */
enum class SessionEnd(val wire: String) {
    STOPPED("stopped"),
    SWITCHED("switched"),
    PAUSED("paused"),
    RULE("rule"),
    PORTAL("portal"),
    MOVED("moved"),

    /** Left for the spare way into the same server. */
    SPARE("spare"),
    HANDED_OVER("handedOver"),
    REVOKED("revoked"),
    FAILED("failed"),
    SHUTDOWN("shutdown"),

    /** Down with nobody having said why. */
    DROPPED("dropped");

    companion object {
        fun of(wire: String): SessionEnd? = entries.firstOrNull { it.wire == wire }
    }
}

/** Why a session failed, in numbers and words only: no message, which may name the server. */
data class SessionFailure(val code: String, val stage: String? = null, val systemError: Int? = null) {
    constructor(code: ErrorCode, stage: FailureStage?, systemError: Int?) : this(code.wire, stage?.wire, systemError)
}

/**
 * The last sessions of this engine process, oldest first, in memory only. A record names the server
 * by the screen's own id and carries no address, name or key, so it is kept whether or not the log is.
 * A process a network's rule switches to is handed the records of the one it replaces.
 */
object SessionHistory {

    const val KEPT = 10

    private class Entry(
        val serverId: String,
        val container: String,
        val protocol: String,
        val startedWall: Long,
        val startedAt: Long
    ) {
        var endedAt = 0L
        var connected = false
        var receivedBytes = 0L
        var sentBytes = 0L
        var end: SessionEnd? = null
        var failure: SessionFailure? = null

        /** Milliseconds from the start to the first time each step was reached. */
        val reached = EnumMap<SessionStep, Long>(SessionStep::class.java)

        /** What said the session would end, before it did. The first one to say it is the reason. */
        var why: SessionEnd? = null
        var whyFailure: SessionFailure? = null

        val open: Boolean get() = end == null

        val key: String get() = keyOf(startedWall, serverId, container, protocol)
    }

    private val entries = ArrayDeque<Entry>()

    /** One still open is taken as gone now. */
    @Synchronized
    fun begin(serverId: String, container: String, protocol: String, wall: Long = System.currentTimeMillis()) {
        close()
        entries.addLast(Entry(serverId, container, protocol, wall, SystemClock.elapsedRealtime()))
        while (entries.size > KEPT) entries.removeFirst()
    }

    /** A failure told after the session already went down still names why it did. Nothing else does. */
    @Synchronized
    fun cause(end: SessionEnd, failure: SessionFailure? = null) {
        val last = entries.lastOrNull() ?: return
        if (last.open) {
            if (last.why == null) {
                last.why = end
                last.whyFailure = failure
            }
            return
        }
        if (end == SessionEnd.FAILED && last.end == SessionEnd.DROPPED) {
            last.end = end
            last.failure = failure
        }
    }

    @Synchronized
    fun connected() {
        entries.lastOrNull()?.takeIf { it.open }?.connected = true
    }

    /** [at] is on the clock of [SystemClock.elapsedRealtime]. Only the first time counts. */
    @Synchronized
    fun reached(step: SessionStep, at: Long) {
        val last = entries.lastOrNull()?.takeIf { it.open } ?: return
        if (step !in last.reached) last.reached[step] = (at - last.startedAt).coerceAtLeast(0)
    }

    /** The session's totals so far. */
    @Synchronized
    fun counted(receivedBytes: Long, sentBytes: Long) {
        val last = entries.lastOrNull()?.takeIf { it.open } ?: return
        last.receivedBytes = receivedBytes
        last.sentBytes = sentBytes
    }

    /** Whether a session was open to close. */
    @Synchronized
    fun close(): Boolean {
        val last = entries.lastOrNull()?.takeIf { it.open } ?: return false
        last.endedAt = SystemClock.elapsedRealtime()
        last.end = last.why ?: SessionEnd.DROPPED
        last.failure = last.whyFailure
        return true
    }

    /** In the shape the desktop service sends, the open session measured to now. */
    @Synchronized
    fun toJson(): String = render(handingOn = false)

    /** For the process taking the session over: the open one ends here, the way it was told it would. */
    @Synchronized
    fun handedOn(): String = render(handingOn = true)

    /** Records of [handedOn] older than the sessions here. One this process already has is kept as it is. */
    @Synchronized
    fun adopt(json: String) {
        val known = entries.mapTo(HashSet()) { it.key }
        val adopted = recordsOf(json).mapNotNull(::entryOf).filter { known.add(it.key) }
        if (adopted.isEmpty()) return
        val open = entries.lastOrNull()?.takeIf { it.open }
        val closed = (entries.filter { !it.open } + adopted).sortedBy { it.startedWall }
        entries.clear()
        entries.addAll(closed)
        open?.let(entries::addLast)
        while (entries.size > KEPT) entries.removeFirst()
    }

    /** The window's view across processes: a record listed twice comes from the first list, the last [KEPT] by start. */
    fun merged(lists: List<String>): String {
        val seen = HashSet<String>()
        val records = lists.flatMap(::recordsOf).filter { seen.add(keyOf(it)) }
        return JSONArray(records.sortedBy { it.optLong("startedMillis") }.takeLast(KEPT)).toString()
    }

    private fun render(handingOn: Boolean): String {
        val now = SystemClock.elapsedRealtime()
        val listed = JSONArray()
        for (entry in entries) {
            val record = JSONObject()
                .put("startedMillis", entry.startedWall)
                .put("durationMillis", (if (entry.open) now else entry.endedAt) - entry.startedAt)
                .put("connected", entry.connected)
                .put("receivedBytes", entry.receivedBytes)
                .put("sentBytes", entry.sentBytes)
            if (entry.serverId.isNotEmpty()) record.put("serverId", entry.serverId)
            if (entry.container.isNotEmpty()) record.put("container", entry.container)
            if (entry.protocol.isNotEmpty()) record.put("protocol", entry.protocol)
            if (entry.reached.isNotEmpty()) record.put("stages", stagesOf(entry))
            val ending = entry.open && handingOn
            (if (ending) entry.why ?: SessionEnd.DROPPED else entry.end)?.let { record.put("end", it.wire) }
            (if (ending) entry.whyFailure else entry.failure)?.let { failure ->
                record.put("failure", failure.code)
                failure.stage?.let { record.put("failureStage", it) }
                failure.systemError?.let { record.put("systemError", it) }
            }
            listed.put(record)
        }
        return listed.toString()
    }

    private fun stagesOf(entry: Entry) = JSONArray().apply {
        entry.reached.forEach { (step, after) -> put(JSONObject().put("name", step.wire).put("afterMillis", after)) }
    }

    /** Started at the same wall millisecond on the same server: nothing finer tells two records apart. */
    private fun keyOf(startedWall: Long, serverId: String, container: String, protocol: String) =
        "$startedWall|$serverId|$container|$protocol"

    private fun keyOf(record: JSONObject) = keyOf(
        record.optLong("startedMillis"),
        record.optString("serverId"),
        record.optString("container"),
        record.optString("protocol"),
    )

    private fun recordsOf(json: String): List<JSONObject> = try {
        val listed = JSONArray(json)
        (0 until listed.length()).mapNotNull(listed::optJSONObject)
    } catch (e: JSONException) {
        Log.w(TAG, "A list of sessions does not parse")
        emptyList()
    }

    /** Placed on this process's clock by its wall start, which is all a record says of when it began. */
    private fun entryOf(record: JSONObject): Entry? {
        val end = SessionEnd.of(record.optString("end")) ?: return null
        val startedWall = record.optLong("startedMillis")
        val startedAt = SystemClock.elapsedRealtime() - (System.currentTimeMillis() - startedWall)
        return Entry(
            record.optString("serverId"),
            record.optString("container"),
            record.optString("protocol"),
            startedWall,
            startedAt,
        ).apply {
            endedAt = startedAt + record.optLong("durationMillis")
            connected = record.optBoolean("connected")
            receivedBytes = record.optLong("receivedBytes")
            sentBytes = record.optLong("sentBytes")
            this.end = end
            val stages = record.optJSONArray("stages") ?: JSONArray()
            for (index in 0 until stages.length()) {
                val stage = stages.optJSONObject(index) ?: continue
                SessionStep.of(stage.optString("name"))?.let { reached[it] = stage.optLong("afterMillis") }
            }
            failure = record.optString("failure").ifEmpty { null }?.let { code ->
                SessionFailure(
                    code,
                    record.optString("failureStage").ifEmpty { null },
                    if (record.has("systemError")) record.optInt("systemError") else null,
                )
            }
        }
    }

    @Synchronized
    internal fun clear() = entries.clear()
}
