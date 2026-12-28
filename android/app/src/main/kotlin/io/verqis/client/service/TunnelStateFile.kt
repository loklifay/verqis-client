package io.verqis.client.service

import android.app.Application
import android.os.SystemClock
import io.verqis.client.ProtoStore
import io.verqis.client.protocol.TunnelState
import io.verqis.client.util.Log
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.serialization.Serializable

/**
 * The tunnel's last word for the processes without a binding: the tile, the widget, remote
 * control, diagnostics. Fields are numbered in declaration order, and new ones go at the end only.
 * Always-on and lockdown are null where nobody could ask, which is not «off».
 */
@Serializable
data class TunnelStateDocument(
    val state: TunnelState = TunnelState.DISCONNECTED,
    val serverName: String? = null,
    val family: TunnelFamily? = null,
    val alwaysOn: Boolean? = null,
    val lockdown: Boolean? = null,
    val anonymous: Boolean = false,
    val proxy: Boolean = false,
    /** `elapsedRealtime` of the write. A negative age is a reboot since. */
    val writtenAt: Long = 0L,
    /** The session the state is about, which a stop from outside names. 0 where no service wrote one. */
    val session: Long = 0L,
    /**
     * Raised and not stopped by hand since, through pauses, waits and a process that died. A write that carries
     * null keeps what the file holds.
     */
    val upWanted: Boolean? = null,
    /** `elapsedRealtime` the session came up, which a widget's chronometer counts from. 0 while it is not up. */
    val connectedSince: Long = 0L,
    /** `elapsedRealtime` a pause ends. 0 for none. */
    val pausedUntil: Long = 0L,
    val serverId: String? = null,
    /** Lowercase ISO 3166-1 alpha-2, also the name of the flag. */
    val country: String? = null,
    /** The raised server first, then the rest of its group in the order «Change server» steps through. */
    val servers: List<WidgetServer> = emptyList()
) {
    /** A session down whose server is gone: nothing here offers to raise it. */
    fun forgotten(): TunnelStateDocument = copy(
        state = TunnelState.DISCONNECTED,
        serverName = null,
        family = null,
        upWanted = false,
        connectedSince = 0L,
        pausedUntil = 0L,
        serverId = null,
        country = null,
        servers = emptyList()
    )
}

@Serializable
data class WidgetServer(
    val id: String,
    val name: String,
    val country: String? = null,
    val family: TunnelFamily? = null
)

object TunnelStateFile {
    private const val NAME = "vpnState"
    private const val TAG = "TunnelStateFile"
    private const val READS = 3
    private const val REREAD_MILLIS = 200L

    private val store = ProtoStore(NAME, TunnelStateDocument(), TunnelStateDocument.serializer(), TAG)

    @Volatile
    private var application: Application? = null

    /** In every process of the app, with its application, before anything reads or writes. */
    fun init(app: Application) {
        application = app
        store.init(app)
    }

    suspend fun read(): TunnelStateDocument = store.get()

    /** Where a document that cannot be read must not pass for «disconnected». */
    suspend fun readOrThrow(): TunnelStateDocument = store.getOrThrow()

    /** Null where no try reads the file. */
    suspend fun readRetried(read: suspend () -> TunnelStateDocument = ::readOrThrow): TunnelStateDocument? {
        for (attempt in 1..READS) {
            try {
                return read()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Log.w(TAG, "Failed to read the state, attempt $attempt: ${e.javaClass.simpleName}")
            }
            if (attempt < READS) delay(REREAD_MILLIS * attempt)
        }
        return null
    }

    fun documents(): Flow<TunnelStateDocument> = store.dataFlow()

    /** [stored] without [written] is a change that kept the document found. */
    private class Outcome(val stored: Boolean, val written: TunnelStateDocument?)

    /** Writes what [change] answers stamped with the moment, and tells the widget. Null leaves the document found. */
    private suspend fun stamp(change: (TunnelStateDocument) -> TunnelStateDocument?): Outcome =
        put { found -> change(found)?.copy(writtenAt = SystemClock.elapsedRealtime()) }

    private suspend fun put(change: (TunnelStateDocument) -> TunnelStateDocument?): Outcome {
        var changed: TunnelStateDocument? = null
        val stored = store.update { found ->
            changed = change(found)
            changed ?: found
        }
        val written = changed?.takeIf { stored }
        if (written != null) application?.let { TunnelServices.installedDependencies?.stateWritten(it) }
        return Outcome(stored, written)
    }

    /** Answers whether the document was written. */
    suspend fun update(change: (TunnelStateDocument) -> TunnelStateDocument): Boolean = stamp(change).stored

    suspend fun write(document: TunnelStateDocument): Boolean = update { document }

    /** Keeps the old timestamp: the state may be from a process that died. False for a failed write. */
    suspend fun hideServerName(hidden: Boolean): Boolean =
        put { found -> if (found.anonymous == hidden) null else found.copy(anonymous = hidden) }.stored

    /**
     * A service's own [document]. Once it wrote the file ([claimed]), a late write yields to a live session of another
     * number, or to a start of another engine no service has numbered yet. A session [passedOn] yields to one that
     * is down too, and a forgotten one stays forgotten.
     */
    suspend fun writeSession(document: TunnelStateDocument, claimed: Boolean, passedOn: Boolean = false): SessionWrite {
        val outcome = stamp { found ->
            val own = if (document.upWanted == null) document.copy(upWanted = found.upWanted) else document
            val another = if (found.session != 0L) {
                found.session != own.session
            } else {
                own.session != 0L && found.family?.owner != own.family?.owner
            }
            val takenOver = claimed && another && (found.state != TunnelState.DISCONNECTED || passedOn)
            val forgotten = found.session == own.session && found.state == TunnelState.DISCONNECTED &&
                found.family == null && own.state == TunnelState.DISCONNECTED
            when {
                takenOver -> null
                forgotten -> own.forgotten()
                else -> own
            }
        }
        return when {
            !outcome.stored -> SessionWrite.FAILED
            outcome.written == null -> SessionWrite.TAKEN_OVER
            else -> SessionWrite.WRITTEN
        }
    }

    /**
     * [change] only while the document is still [seen], so a guess from a read does not land on what a service
     * wrote since. Answers the document written, or null when nothing was.
     */
    suspend fun replace(seen: TunnelStateDocument, change: (TunnelStateDocument) -> TunnelStateDocument): TunnelStateDocument? =
        stamp { found -> if (found == seen) change(found) else null }.written
}

enum class SessionWrite { WRITTEN, TAKEN_OVER, FAILED }
