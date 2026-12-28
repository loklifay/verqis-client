package io.verqis.client

import android.content.Context
import android.net.VpnService
import android.os.SystemClock
import io.verqis.client.ikev2.stopProvisionedIkev2
import io.verqis.client.ikev2.systemIkev2Held
import io.verqis.client.service.ConfigRecord
import io.verqis.client.service.HandedStart
import io.verqis.client.service.SealedConfigRecord
import io.verqis.client.service.ServerCircle
import io.verqis.client.service.ServiceOwner
import io.verqis.client.service.TunnelExtras
import io.verqis.client.service.TunnelFamily
import io.verqis.client.service.TunnelStateDocument
import io.verqis.client.service.TunnelStateFile
import io.verqis.client.service.WidgetServer
import io.verqis.client.service.isTunnelProcessAlive
import io.verqis.client.service.putSession
import io.verqis.client.service.startTunnelService
import io.verqis.client.service.stopTunnelService
import io.verqis.client.service.widgetServerOf
import io.verqis.client.util.Log
import io.verqis.client.util.Prefs
import io.verqis.client.protocol.TunnelState
import io.verqis.client.protocol.proxyProfileOf
import io.verqis.client.protocol.TunnelState.CONNECTED
import io.verqis.client.protocol.TunnelState.CONNECTING
import io.verqis.client.protocol.TunnelState.DISCONNECTED
import io.verqis.client.protocol.TunnelState.DISCONNECTING
import io.verqis.client.widgetSettledState
import org.json.JSONException
import org.json.JSONObject

private const val TAG = "RemoteTunnelControl"

enum class RemoteOutcome {
    STARTING,
    STOPPING,

    /** The session's process holds it up already, and the state file is left saying so. */
    ALREADY_UP,

    /** The tunnel's process was already gone, and the state file, where it can be read, now says so. */
    ALREADY_DOWN,
    NO_CONFIG,

    /** Only an activity may ask for it, and the caller decides whether it can start one. */
    NO_CONSENT,
    START_REFUSED
}

/** The family is the one the same read found, which a consent asked for afterwards has to raise. */
class RemoteStart(val outcome: RemoteOutcome, val family: TunnelFamily? = null)

/**
 * The tile, the widget and external commands have no app to ask, so each reads the state file and writes
 * its guess there ahead of the service, which takes a second to say the same. Starting raises the last
 * config, the stop goes to the owner the file names, which takes it as a stop by hand.
 */
class RemoteTunnelControl(
    private val context: Context,
    private val record: ConfigRecord = SealedConfigRecord,
    private val stateFile: suspend () -> TunnelStateDocument = TunnelStateFile::readOrThrow
) {

    /** Null where no try reads the file, so a toggle has nothing to go by. */
    suspend fun settledState(): TunnelState? = readState()?.let(context::settledStateOf)

    suspend fun connect(byItself: Boolean = false): RemoteOutcome = start(byItself).outcome

    suspend fun start(byItself: Boolean = false): RemoteStart {
        val state = readState() ?: return RemoteStart(RemoteOutcome.NO_CONFIG)
        val family = state.family
        if (family == null || state.serverName == null) {
            Log.w(TAG, "Nothing to connect with")
            return RemoteStart(RemoteOutcome.NO_CONFIG)
        }
        // The service answers a start of a live session without a change of state, so a guess would stay unanswered.
        if (isHeldUp(state)) {
            Log.d(TAG, "The tunnel is up already")
            return RemoteStart(RemoteOutcome.ALREADY_UP, family)
        }
        if (!state.proxy && VpnService.prepare(context) != null) {
            Log.w(TAG, "The VPN permission has not been granted")
            return RemoteStart(RemoteOutcome.NO_CONSENT, family)
        }
        Log.d(TAG, "Raising the tunnel")
        val guess = TunnelStateFile.replace(state) { it.launched() }
        if (!startTunnelService(context, family.owner) { if (byItself) putExtra(TunnelExtras.BY_ITSELF, true) }) {
            guess?.let { TunnelStateFile.replace(it) { state } }
            return RemoteStart(RemoteOutcome.START_REFUSED, family)
        }
        return RemoteStart(RemoteOutcome.STARTING, family)
    }

    /**
     * Raises [serverId], the last session's or one of its circle, as a choice by hand, on a tunnel that is down.
     * A raised tunnel steps through its service instead.
     */
    suspend fun startServer(serverId: String): RemoteOutcome {
        val state = readState() ?: return RemoteOutcome.NO_CONFIG
        if (isHeldUp(state)) return RemoteOutcome.ALREADY_UP
        val choice = circleChoice(serverId)
        val family = choice?.servers?.first()?.family
        if (choice == null || family == null) {
            Log.w(TAG, "The server is neither the last session's nor in its circle")
            return RemoteOutcome.NO_CONFIG
        }
        val proxy = proxyProfileOf(choice.config) != null
        if (!proxy && VpnService.prepare(context) != null) return RemoteOutcome.NO_CONSENT
        val handoff = Prefs.configHandoff
        val handed = HandedStart.of(handoff, choice.config.toString()) ?: return RemoteOutcome.START_REFUSED
        Log.d(TAG, "Raising the chosen server")
        val server = choice.servers.first()
        val guess = TunnelStateFile.replace(state) {
            it.launched().copy(
                serverName = server.name.ifEmpty { null },
                family = family,
                proxy = proxy,
                serverId = server.id,
                country = server.country,
                servers = choice.servers
            )
        }
        val started = startTunnelService(context, family.owner) {
            putSession(handed, connectedSince = null)
            putExtra(TunnelExtras.BY_HAND, true)
        }
        if (!started) {
            handed.drop(handoff)
            guess?.let { TunnelStateFile.replace(it) { state } }
            return RemoteOutcome.START_REFUSED
        }
        return RemoteOutcome.STARTING
    }

    /** The config of the chosen server, and the servers as the state file lists them with that one raised. */
    private class CircleChoice(val config: JSONObject, val servers: List<WidgetServer>)

    private fun circleChoice(serverId: String): CircleChoice? = try {
        val base = JSONObject(record.read().accepted.text)
        val circle = ServerCircle.of(base.optJSONArray(ServerCircle.CONFIG_KEY))
        val others = circle?.allAfter(serverId).orEmpty().map { it.server }
        val stop = circle?.stop(serverId)
        val last = widgetServerOf(base)
        when {
            stop != null -> CircleChoice(circle.raise(stop, base.optJSONArray("networkServers")), listOf(stop.server) + others)
            last?.id == serverId -> CircleChoice(base, listOf(last) + others)
            else -> null
        }
    } catch (e: JSONException) {
        Log.w(TAG, "The last config does not parse: ${e.javaClass.simpleName}")
        null
    }

    /** Names no session: the one before it is over, and a stop naming that one is dropped as stale. */
    private fun TunnelStateDocument.launched() = copy(state = CONNECTING, session = 0L, pausedUntil = 0L)

    /**
     * Needs no consent: asking for it to stop would ask permission to stop. The press is the newest wish, so a
     * session that took over since the read is the one stopped, and only its owner is told.
     */
    suspend fun disconnect(): RemoteOutcome {
        var seen = readState() ?: return stopUnread()
        repeat(STOP_READS) {
            val owner = ownerToStop(seen)
            // A session whose process is gone hears no stop, and would otherwise come back after a reboot.
            val stopped = TunnelStateFile.replace(seen) {
                it.copy(state = if (owner != null) DISCONNECTING else DISCONNECTED, upWanted = false)
            }
            if (stopped != null) {
                return stop(owner, seen.session)
            }
            seen = readState() ?: return stopUnread()
        }
        Log.d(TAG, "The state kept moving; stopping what runs without a guess")
        return stop(ownerToStop(seen), seen.session)
    }

    /** The default an unreadable file answers has no family, and would pass a running session for one already down. */
    suspend fun readState(): TunnelStateDocument? = TunnelStateFile.readRetried(stateFile)

    /** Without the file every session that runs is the one pressed for. */
    private fun stopUnread(): RemoteOutcome {
        val owners = ServiceOwner.entries.filter { owner ->
            isTunnelProcessAlive(context, owner) || owner == ServiceOwner.IKEV2 && systemIkev2Held(context)
        }
        Log.w(TAG, "The state cannot be read; stopping ${owners.size} running session(s)")
        if (owners.isEmpty()) return RemoteOutcome.ALREADY_DOWN
        owners.forEach { stop(it, session = 0L) }
        return RemoteOutcome.STOPPING
    }

    private fun stop(owner: ServiceOwner?, session: Long): RemoteOutcome {
        if (owner == null) {
            Log.d(TAG, "The tunnel process is gone; settling the state")
            return RemoteOutcome.ALREADY_DOWN
        }
        Log.d(TAG, "Stopping the tunnel")
        val told = stopTunnelService(context, owner, switching = false, session = session)
        // A broadcast reaches no process, and the system's session must not outlive the press.
        if (!told && owner == ServiceOwner.IKEV2 && !isTunnelProcessAlive(context, owner)) stopProvisionedIkev2(context)
        return RemoteOutcome.STOPPING
    }

    /** What a live owner wrote stands as it is, so nothing is left to settle. */
    private fun isHeldUp(state: TunnelStateDocument): Boolean = state.state in SESSION_HELD && liveOwnerOf(state) != null

    private fun liveOwnerOf(state: TunnelStateDocument): ServiceOwner? =
        state.family?.takeIf { context.sessionAlive(it) }?.owner

    /** A start already accepted shows only as a fresh «connecting» until its process comes up, and is stopped too. */
    private fun ownerToStop(state: TunnelStateDocument): ServiceOwner? =
        liveOwnerOf(state) ?: state.family?.takeIf { context.settledStateOf(state) == CONNECTING }?.owner
}

/** Reads of a document that changes between the read and the guess before the stop goes without one. */
private const val STOP_READS = 3

private val SESSION_HELD = setOf(CONNECTING, CONNECTED, TunnelState.RECONNECTING, TunnelState.WAITING)

/** Settled: a «disconnecting» nobody is left to finish would otherwise swallow every press. */
fun Context.settledStateOf(state: TunnelStateDocument): TunnelState =
    widgetSettledState(
        state.state,
        ageMillis = SystemClock.elapsedRealtime() - state.writtenAt,
        serviceAlive = state.family?.let { sessionAlive(it) } == true
    )

/** Only the service that lowered the tunnel ends its pause early: the end outlives that process and a reboot in the file. */
internal fun Context.pausedNow(state: TunnelStateDocument): Boolean {
    val now = SystemClock.elapsedRealtime()
    if (state.pausedUntil <= now || state.writtenAt > now) return false
    return state.family?.let { isTunnelProcessAlive(this, it.owner) } == true
}

/** The system's IKEv2 profile outlives the process that followed it, and is held up all the same. */
internal fun Context.sessionAlive(family: TunnelFamily): Boolean =
    isTunnelProcessAlive(this, family.owner) || family == TunnelFamily.IKEV2 && systemIkev2Held(this)
