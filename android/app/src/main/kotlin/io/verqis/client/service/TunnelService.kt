package io.verqis.client.service

import android.app.AlarmManager
import android.app.KeyguardManager
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.ServiceConnection
import android.content.pm.ServiceInfo
import android.content.res.Configuration
import android.net.Network
import android.net.VpnManager
import android.net.VpnService
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.PowerManager
import android.os.Process
import android.os.SystemClock
import androidx.annotation.VisibleForTesting
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import androidx.core.content.getSystemService
import io.verqis.client.LatestWriter
import io.verqis.client.SwitchHold
import io.verqis.client.localized
import io.verqis.client.protocol.CodedException
import io.verqis.client.protocol.EngineFailure
import io.verqis.client.protocol.ErrorCode
import io.verqis.client.protocol.FailureStage
import io.verqis.client.protocol.HopBand
import io.verqis.client.protocol.InterfaceMemo
import io.verqis.client.protocol.LiveAnswer
import io.verqis.client.protocol.ProxyGuest
import io.verqis.client.protocol.REACH_TIMEOUT_MS
import io.verqis.client.protocol.SessionState
import io.verqis.client.protocol.SessionStep
import io.verqis.client.protocol.SystemInterfaceBuilder
import io.verqis.client.protocol.TrafficCover
import io.verqis.client.protocol.TunnelEngine
import io.verqis.client.protocol.TunnelState
import io.verqis.client.protocol.TunnelState.CONNECTED
import io.verqis.client.protocol.TunnelState.CONNECTING
import io.verqis.client.protocol.TunnelState.DISCONNECTED
import io.verqis.client.protocol.TunnelState.DISCONNECTING
import io.verqis.client.protocol.TunnelState.RECONNECTING
import io.verqis.client.protocol.TunnelState.WAITING
import io.verqis.client.protocol.TunnelState.UNKNOWN
import io.verqis.client.protocol.TunnelStatistics
import io.verqis.client.protocol.appName
import io.verqis.client.protocol.establishHolding
import io.verqis.client.protocol.holdingConfigOf
import io.verqis.client.protocol.proxyProfileOf
import io.verqis.client.protocol.requireProxyProfile
import io.verqis.client.protocol.serverResolvers
import io.verqis.client.protocol.ensureListenable
import io.verqis.client.protocol.systemErrorOf
import io.verqis.client.awg.forgetAutoBypass
import io.verqis.client.awg.lookupServerEncrypted
import io.verqis.client.util.ChannelUse
import io.verqis.client.util.ConfigHandoff
import io.verqis.client.util.DualPathMode
import io.verqis.client.util.DualPathPolicy
import io.verqis.client.util.EngineLoadException
import io.verqis.client.util.HoldClock
import io.verqis.client.util.LinkSizes
import io.verqis.client.util.Log
import io.verqis.client.util.NETWORK_SERVER_SETTLE_MILLIS
import io.verqis.client.util.NetworkChange
import io.verqis.client.util.NetworkFingerprint
import io.verqis.client.util.NetworkServerChoice
import io.verqis.client.util.NetworkServers
import io.verqis.client.util.NetworkStanding
import io.verqis.client.util.NetworkTransport
import io.verqis.client.util.NetworkWay
import io.verqis.client.util.PassedWays
import io.verqis.client.util.Prefs
import io.verqis.client.util.RAISE_CHECK_MILLIS
import io.verqis.client.util.RAISE_LIMIT_MILLIS
import io.verqis.client.util.RaiseStep
import io.verqis.client.util.RaiseWatch
import io.verqis.client.util.Reachability
import io.verqis.client.util.RecordRevision
import io.verqis.client.util.RecoveryStep
import io.verqis.client.util.SESSION_UP_WITHOUT_HANDSHAKE
import io.verqis.client.util.SecondChannel
import io.verqis.client.util.SecondChannelState
import io.verqis.client.util.SessionRecovery
import io.verqis.client.util.SilenceAfterReconnect
import io.verqis.client.util.StallWatch
import io.verqis.client.util.StarvedWatch
import io.verqis.client.util.Subnet
import io.verqis.client.util.TunnelSpeedMeter
import io.verqis.client.util.UnderlayListener
import io.verqis.client.util.UnderlayWatcher
import io.verqis.client.util.UnderlyingReachability
import io.verqis.client.util.UnheardWatch
import io.verqis.client.util.UpLinks
import io.verqis.client.util.activeNetworkFingerprint
import io.verqis.client.util.alternativeTransport
import io.verqis.client.util.fingerprintOf
import io.verqis.client.util.fingerprintOfEntry
import io.verqis.client.util.fitsSession
import io.verqis.client.util.registrationRetryDelay
import io.verqis.client.util.transportOf
import io.verqis.client.wireguard.AnsweringAddress
import io.verqis.client.vpnConsentGiven
import io.verqis.client.xray.CancellableProbe
import java.io.Closeable
import java.net.UnknownHostException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import kotlin.random.Random
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.isActive
import kotlinx.coroutines.joinAll
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import org.json.JSONTokener

private const val TAG = "TunnelService"

private const val STOP_WAIT_MILLIS = 5_000L

/** From the session going down: the raise it cancels, the engine's own stop, and the state that stop sets. */
private const val STOP_DEADLINE_MILLIS = 3 * STOP_WAIT_MILLIS
private const val LET_THROUGH_KEY = "APPS_LET_THROUGH"
private const val WRITE_WAIT_MILLIS = 2_000L
private const val FIRST_NETWORK_WAIT_MILLIS = 2_000L
private const val HOLD_RETRY_MILLIS = 1_000L

/** A network that just opened may carry traffic before its resolver answers. */
private const val LOOKUP_RETRY_MILLIS = 2_000L
private const val KILL_AFTER_STOP_MILLIS = 5_000L
private const val HOLD_DEADLINE_MILLIS = 90_000L

private const val RAISE_CLOCK_MILLIS = 15_000L
private const val STATISTICS_MILLIS = 1_000L
private const val SPEED_MILLIS = 1_000L
private const val WAKE_STEP_DELAY_MILLIS = 5_000L
private const val LIVE_LINK_WAIT_MILLIS = 500L
private const val PROBE_LINK_WAIT_MILLIS = 4_000L
private const val MINUTE_MILLIS = 60_000L
private const val REPLACED_SESSIONS_KEPT = 8

/** The window judges a way in for up to two of its ninety second thresholds: before that the way is its to leave. */
private const val SPARE_PROVEN_MILLIS = 180_000L

/** Nine handshakes of the engine, and well before its own ninety seconds take the interface down. */
private const val SPARE_WAIT_MILLIS = 45_000L
private const val SPARE_LOOK_MILLIS = 5_000L

/** Past the new owner's raise clock, which raises once more before it gives up: a refusal still brings the session back. */
private const val SWITCH_ANSWER_DEADLINE_MILLIS = 2 * (RAISE_LIMIT_MILLIS + RAISE_CHECK_MILLIS) + MINUTE_MILLIS

/** A refused `establish` leaves the old interface running, so its moved local networks are retried this often. */
private val REBUILD_RETRY_MILLIS = longArrayOf(2_000L, 5_000L, 15_000L, 30_000L)
private const val REBUILD_FOR_APP_MILLIS = 60_000L
private const val PAUSE_ALARM_REQUEST = 0
private const val XRAY_PROBE_CANCELLED = "Cancelled"

/** A switch waits this long for a record it cannot open, then the session stays where it is. */
private val SWITCH_RECORD_RETRY_MILLIS = longArrayOf(1_000L, 3_000L, 10_000L)

/** A return the service owes that failed, a resolver still down say, is tried again this often before it gives up. */
private val RETURN_RETRY_MILLIS = longArrayOf(5_000L, 15_000L, 30_000L, 60_000L)

private val SESSION_UP = setOf(CONNECTED, RECONNECTING, CONNECTING, WAITING)
private val SESSION_DOWN = setOf(UNKNOWN, DISCONNECTED)

/** The parts of a config the notification and the state file show. */
private data class Manners(
    val serverName: String = "",
    val country: String = "",
    val quiet: Boolean = false,
    val anonymous: Boolean = false,
    val hiddenOnLockScreen: Boolean = false,
    val refusalNotices: Boolean = false,
    val parts: NotificationParts = NotificationParts()
) {
    companion object {
        fun of(config: JSONObject) = Manners(
            serverName = config.optString("description"),
            country = config.optString("sessionCountry"),
            quiet = config.optBoolean("quietNotification"),
            anonymous = config.optBoolean(ANONYMOUS_KEY),
            hiddenOnLockScreen = config.optBoolean("hiddenOnLockScreen"),
            refusalNotices = config.optBoolean("blockedAppsNotify"),
            parts = NotificationParts.of(config)
        )
    }
}

private data class PingPlan(val route: PingRoute, val everyMillis: Long)

/** The rules of servers by network with what they were built from, which a session the service raises carries on. */
private class ServerRules(val servers: NetworkServers, val entries: JSONArray, val base: NetworkWay, val baseConfig: String) {
    val baseServerId: String get() = base.serverId
}

/** Counts of what the window gave beside a config: what came during a live change is newer than what it carries. */
private data class Given(val rules: Int = 0, val circle: Int = 0, val hopping: Int = 0, val dualPath: Int = 0)

/** [deadline] is on `elapsedRealtime`, which setting the wall clock does not move. */
private class Pause(val deadline: Long) {
    fun leftMillis(): Long = (deadline - SystemClock.elapsedRealtime()).coerceAtLeast(0L)
}

/** [cancelled] is read off the thread that cancels: a probe cut short answers nothing it found. */
private class SessionProbe(private val probe: CancellableProbe) : AutoCloseable by probe {
    @Volatile
    var cancelled = false
        private set

    fun run(asked: XrayProbeRequest): String = asked.ask(probe)

    fun cancel() {
        cancelled = true
        probe.cancel()
    }
}

private fun locationOf(config: JSONObject): LocationPoint? {
    val block = config.optJSONObject("locationOverride") ?: return null
    if (!block.has("latitude") || !block.has("longitude")) return null
    val latitude = block.optDouble("latitude")
    val longitude = block.optDouble("longitude")
    if (latitude.isNaN() || longitude.isNaN()) return null
    return LocationPoint(latitude, longitude)
}

private fun dualPathOf(config: JSONObject): DualPathMode = DualPathMode.of(config.optString(DualPathMode.CONFIG_KEY))

private fun trustedNetworksOf(config: JSONObject): List<NetworkFingerprint> {
    val entries = config.optJSONArray("trustedNetworks") ?: return emptyList()
    return (0 until entries.length()).mapNotNull { index -> entries.optJSONObject(index)?.let(::fingerprintOfEntry) }
}

/**
 * The VPN service of one engine process, holding one session at a time. Every field below belongs
 * to the main thread unless it is marked volatile, and the engine runs off it.
 */
abstract class TunnelService : VpnService() {

    protected abstract val owner: ServiceOwner

    private val dependencies: TunnelDependencies get() = TunnelServices.dependencies
    private val handoff: ConfigHandoff get() = dependencies.configHandoff

    private val mainHandler = Handler(Looper.getMainLooper())
    private val mainScope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val workScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    /** Engine commands run one after another, in the order the main thread gave them. */
    private val commandScope = CoroutineScope(SupervisorJob() + Dispatchers.IO.limitedParallelism(1))
    private val diskScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    private val state = SessionState()

    /** The last state [onState] was called with. [state] is ahead of it until the main thread comes to the change. */
    private var heard = state.value

    /** Moved by every start and stop: the engine object outlives sessions, so it cannot tell them apart. */
    @Volatile
    private var generation = 0

    /** [generation] as other processes see it: a new process counts from zero again. */
    private var sessionId = 0L

    /** By who asked and under which number. A start or a stop cancels them all, the asker its own or by leaving. */
    private val xrayProbes = ConcurrentHashMap<Pair<Messenger, Int>, SessionProbe>()

    /** The session whose document reached the state file, written from the disk's coroutine. */
    @Volatile
    private var claimedSession = 0L

    /** The latest sessions this process replaced: a stop pressed for one of them came before the start after it. */
    private val replacedSessions = ArrayDeque<Long>()

    @Volatile
    private var engine: TunnelEngine? = null
    private var family: TunnelFamily? = null

    /** Raises, re-raises and measurements not over yet, a later one queued behind the rest: ending them takes every one. */
    private val raises = mutableListOf<Job>()
    private var stopJob: Job? = null
    private var stopDeadline: Job? = null
    private var pendingStart: PendingStart? = null

    /** A redelivered start waiting for the wish on disk. A stop or a later start takes its place. */
    private var wishAwaited: Intent? = null

    @Volatile
    private var proxySession = false
    private var toldProxyClients = -1
    private var countsBytes = true
    private var configDigest = ""
    private var sessionServerId = ""
    private var sessionReading = SessionReading.NONE
    private var passedWays: PassedWays? = null
    private var manners = Manners()
    private var locationPoint: LocationPoint? = null
    private var locationFed = false
    private var reconnectOnNetworkChange = true
    private var trustedNetworks: List<NetworkFingerprint> = emptyList()
    private var serverRules: ServerRules? = null
    private var circle: ServerCircle? = null

    /** A press of «Change server» under way: a second one would leave the server the first is raising. */
    private var steppingCircle = false

    private var given = Given()

    private var hopBand = HopBand.NONE
    private var hand = false
    private var handNetwork: NetworkFingerprint? = null
    private var judgeJob: Job? = null
    private var judging = false
    private var judgeAgain = false

    /** The one way out of a silent way in, taken without the window. Null once taken or called off. */
    private var spare: SpareWay? = null
    private var departing: SpareWay? = null
    private var spareRaise: SpareRaise? = null
    private var spareJob: Job? = null
    private var linkCarries = true

    private var connectedSince = 0L
    private var connectedAtWall = 0L
    private var carriedSince = 0L
    private var stopAsked = false

    /** Null until this process raises or is stopped by hand, so its writes keep what the state file holds. */
    private var upWanted: Boolean? = null

    /** Always-on and lockdown as the state file was last given them, null before this process gave it any. */
    private var offeredGuard: Pair<Boolean?, Boolean?>? = null
    private var downByRule = false

    /** The trusted network [downByRule] lowered the session on. */
    private var downOn: NetworkFingerprint? = null

    /** The network a return raises on although it is trusted: the session it brings back was raised there by hand. */
    private var overruledOn: NetworkFingerprint? = null
    private var downForPortal = false
    private var handedOver = false

    /** The session this process gave to another, read from the disk's coroutine: a write of it queued before yields. */
    @Volatile
    private var passedOnSession = 0L
    private var bound = false
    private var pause: Pause? = null
    private var pauseJob: Job? = null

    /** The tunnel comes back by itself after a trusted network, a portal or a pause. Only its session or a hand settles that. */
    private var returnOwed = false
    private var returnTries = 0
    private var returnRetry: Job? = null

    /** Deleted while the record did not open: forgotten once it does, ahead of anything raised from it. */
    private var deletedServers = emptySet<String>()
    private var forgetRetry: Job? = null
    private var handOverFrom: String? = null
    private var handOverSession = 0L

    /** Where a network's rule took the session. The screen follows it there. */
    private var movedTo: ServiceOwner? = null
    private var holdBy: String? = null
    private var holdDeadline: Job? = null
    private var switchAway: SwitchAway? = null

    /** A switch whose config is being sealed. A later one takes its place. */
    private var sealingSwitch: SealingSwitch? = null
    private var switchedFrom: SwitchedFrom? = null
    private var switchStopGeneration = -1
    private var lastStartId = 0
    private var destroying = false

    @Volatile
    private var teardownDone = false

    /** A later instance in this process holds its own session, which this one's insurance must not end. */
    private val birth = births.incrementAndGet()

    /** The holding interface a test raises in place of `establish`, which Robolectric cannot build. */
    @VisibleForTesting
    internal var holdingForTest: (() -> Closeable?)? = null

    private val switchHold = SwitchHold { holdingForTest.let { if (it != null) it() else openHolding() } }
    private val editLock = Mutex()

    private lateinit var lastConfig: LastConfig
    private lateinit var stateWriter: LatestWriter<TunnelStateDocument>
    private lateinit var hiddenNameWriter: LatestWriter<Boolean>
    private lateinit var notification: TunnelNotification
    private lateinit var speedMeter: TunnelSpeedMeter
    private lateinit var secondChannel: SecondChannel
    private lateinit var upLinks: UpLinks
    private lateinit var reachability: UnderlyingReachability
    private lateinit var linkSizes: LinkSizes
    private lateinit var letThrough: LetThrough
    private lateinit var refusalNotice: RefusalNotice

    /** Robolectric does not call a registered network callback, so a test names the network through this. */
    @VisibleForTesting
    lateinit var underlay: UnderlayWatcher
        private set

    @VisibleForTesting
    internal var alwaysOnForTest: Boolean? = null

    @VisibleForTesting
    internal var lockdownForTest: Boolean? = null

    /** Robolectric's `startForegroundService` never refuses, so a test refuses through this. */
    @VisibleForTesting
    internal var startOwner: (ServiceOwner, Intent.() -> Unit) -> Boolean = { target, extras ->
        startTunnelService(this, target, extras)
    }

    @VisibleForTesting
    internal var killProcess: () -> Unit = { Process.killProcess(Process.myPid()) }

    private var watching = false
    private var watchJob: Job? = null
    private var reachBusy = false
    private var reachAgain = false

    // Size of the link under the session when it was raised, and the size the interface was built for.
    @Volatile
    private var linkMtuAtRaise = 0

    @Volatile
    private var sessionMtu = 0

    @Volatile
    private var sessionRoom = false

    private val stallWatch = StallWatch()
    private val unheardWatch = UnheardWatch()
    private val starvedWatch = StarvedWatch()
    private val recovery = SessionRecovery()
    private val silence = SilenceAfterReconnect()
    private val dualPath = DualPathPolicy()

    /** The engine's last [DualPathPolicy.meteredCeiling], null before a session told it any. */
    private var toldCeiling: Long? = null
    private val raiseWatch = RaiseWatch()
    private val channelUse = ChannelUse()
    private val holdClock = HoldClock(SystemClock::elapsedRealtime)
    private var healthJob: Job? = null
    private var doubt = false
    private var raiseClockJob: Job? = null
    private var channelTimer: Runnable? = null

    @Volatile
    private var namedNetworks: Array<Network>? = null
    private var networksNamed = false

    /** The clients that asked for statistics, by the messenger they asked from. Main thread only. */
    private val statisticsFor = mutableSetOf<Messenger>()
    private var statisticsJob: Job? = null
    private var speedJob: Job? = null
    private var lastSpeedLine: String? = null
    private var pingJob: Job? = null
    private var pinger: Pinger? = null

    /** What the ping under way was started for, null without one. */
    private var pingPlan: PingPlan? = null
    private var lastPingLine: String? = null
    private var pingRoute: PingRoute = PingRoute.Tunnel
    private var postedTexts: NotificationTexts? = null
    private var sleeping = false
    private var wakeJob: Job? = null
    private var rebuildRetry: Job? = null
    private var rebuildFailures = 0
    private var rebuildFailuresOf = -1

    /** Moved by every move under the session, a new gateway or address too, as a size measured before is of another path. */
    private var pathRevision = 0

    /** The networks under the tunnel the refusals counted were about: a new set starts a budget of its own. */
    private var rebuildFailuresFor: Set<Subnet>? = null

    /** Every rebuild for moved local networks was refused, so the interface still routes the ones it was built for. */
    private var localNetworksBehind = false

    /** The same for an app installed since the interface was built. */
    private var appsBehind = false

    /** Raised before any network came, so what it took blind is taken again once one does. */
    @Volatile
    private var raisedBlind = false

    /** Read on the raise's thread, set before the raise starts. */
    @Volatile
    private var waitForNetwork = false
    private var firstNetworkOwed = false

    /** A size the link told while the session was still coming up or its network was closed to the app. */
    private var linkSizeOwed = false

    /** A move onto a network closed to the app, where no handshake passes. */
    private var moveOwed = false

    private var pathOwed = false

    private var interfaceOwed = false

    /** A redelivered start that found no network to ask the trusted networks' rule about. */
    private var trustUndecided = false
    private val consentAttempt by lazy { ConsentAttempt(applicationContext, owner) }
    private var locales = ""
    private var receiversRegistered = false
    private var killTimer: Runnable? = null

    private val clients = MessengerGroup { _, messenger ->
        xrayProbes.forEach { (asked, probe) -> if (asked.first == messenger) probe.cancel() }
        mainHandler.post {
            if (statisticsFor.remove(messenger)) updateStatistics()
        }
    }

    private val messenger = Messenger(Handler(Looper.getMainLooper()) { message ->
        onMessage(message)
        true
    })

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            onBroadcast(intent)
        }
    }

    private val underlayListener = object : UnderlayListener {
        override fun onNetworkChange(changes: Set<NetworkChange>) = onUnderlayChange(changes)

        override fun onLinkHealth(carrying: Boolean) = onLinkHealthChange(carrying)

        override fun onFirstNetwork() = onFirstUnderlay()
    }

    override fun onCreate() {
        super.onCreate()
        lastConfig = LastConfig(dependencies.lastConfig, diskScope)
        EngineSlots.useDoor(dependencies.xrayDoor(applicationContext))
        notification = TunnelNotification(this)
        createNotificationChannels(this)
        locales = resources.configuration.locales.toLanguageTags()
        restoreFromSaved()
        stateWriter = LatestWriter(diskScope) { document -> writeState(document) }
        hiddenNameWriter = LatestWriter(diskScope) { hidden ->
            // A document offered earlier carries the old choice, so it is written first.
            stateWriter.settled()
            TunnelStateFile.hideServerName(hidden)
        }
        mainScope.launch { state.flow.drop(1).collect(::onState) }
        underlay = UnderlayWatcher(this, underlayListener)
        reachability = UnderlyingReachability(this, onChange = ::onReachability)
        reachability.bind()
        secondChannel = SecondChannel(this, ::onChannelHeld, ::onChannelAvailable, ::onChannelLost)
        upLinks = UpLinks(this) {
            Log.d(TAG, "The links of the device changed")
            decideSecondChannel()
        }
        val prefs = owner.serviceClass.simpleName
        linkSizes = LinkSizes(
            read = { Prefs.engine(prefs).read<Int>(it) },
            write = { key, value -> Prefs.engine(prefs).write(key, value) },
            readAt = { Prefs.engine(prefs).read<Long>(it) },
            writeAt = { key, value -> Prefs.engine(prefs).write(key, value) }
        )
        letThrough = LetThrough(
            read = { Prefs.engine(prefs).read<String>(LET_THROUGH_KEY) },
            write = { Prefs.engine(prefs).write(LET_THROUGH_KEY, it) }
        )
        refusalNotice = RefusalNotice(this)
        speedMeter = TunnelSpeedMeter(this)
        registerReceivers()
        adoptSystemSession()
    }

    private fun restoreFromSaved() {
        val saved = lastConfig.read()
        if (saved.isBlank()) return
        try {
            val config = JSONObject(saved)
            manners = Manners.of(config)
            pingRoute = PingRoute.of(proxyProfileOf(config))
            locationPoint = locationOf(config)
        } catch (e: JSONException) {
            Log.e(TAG, "The saved config does not parse: ${e.javaClass.simpleName}")
        }
    }

    override fun onBind(intent: Intent?): IBinder? {
        if (intent?.action == SERVICE_INTERFACE) return super.onBind(intent)
        cancelKillTimer()
        bound = true
        updateStatistics()
        return messenger.binder
    }

    override fun onUnbind(intent: Intent?): Boolean {
        if (intent?.action == SERVICE_INTERFACE) return super.onUnbind(intent)
        bound = false
        clients.clear()
        updateStatistics()
        checkIdle()
        return true
    }

    override fun onRebind(intent: Intent?) {
        if (intent?.action == SERVICE_INTERFACE) {
            super.onRebind(intent)
            return
        }
        cancelKillTimer()
        bound = true
        updateStatistics()
    }

    override fun onRevoke() {
        mainHandler.post {
            Log.i(TAG, "The system revoked the VPN")
            SessionHistory.cause(SessionEnd.REVOKED)
            stopByHuman(switching = false)
        }
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        val now = newConfig.locales.toLanguageTags()
        if (now == locales) return
        locales = now
        createNotificationChannels(this)
        redrawNotification()
    }

    override fun onDestroy() {
        destroying = true
        unregisterReceivers()
        refusalNotice.forgetAll()
        reachability.unbind()
        judgeJob?.cancel()
        releaseHold()
        forgetSwitchAway()
        releaseSecondChannel(noRoom = false)
        stopLocation()
        stopLoops()
        SessionHistory.cause(SessionEnd.SHUTDOWN)
        lower()
        unwatch()
        val stopping = stopJob
        val writesLast = !handedOver
        val deadline = SystemClock.elapsedRealtime() + STOP_WAIT_MILLIS + 2 * WRITE_WAIT_MILLIS
        if (killTimer != null || stopping?.isActive == true) armKillTimer(deadline - SystemClock.elapsedRealtime())
        // Off the main thread: the insurance against a stop that hangs runs on it.
        CoroutineScope(Dispatchers.IO).launch {
            withTimeoutOrNull(STOP_WAIT_MILLIS) { stopping?.join() }
            if (writesLast) stateWriter.offer(withContext(Dispatchers.Main) { stateDocument() })
            withTimeoutOrNull(WRITE_WAIT_MILLIS) { stateWriter.settled() }
            withTimeoutOrNull(WRITE_WAIT_MILLIS) { hiddenNameWriter.settled() }
            withTimeoutOrNull(WRITE_WAIT_MILLIS) { lastConfig.settled() }
            Log.flush()
            mainScope.cancel()
            commandScope.cancel()
            diskScope.cancel()
            stopping?.join()
            teardownDone = true
            workScope.cancel()
        }
        super.onDestroy()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        lastStartId = startId
        val action = intent?.action
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && action == VpnManager.ACTION_VPN_MANAGER_EVENT) {
            onSystemEvent(intent)
            return START_NOT_STICKY
        }
        when (action) {
            TunnelActions.HANDED_OVER -> {
                onHandedOver(intent.getLongExtra(TunnelExtras.HAND_OVER_SESSION, 0L), intent.getStringExtra(TunnelExtras.HANDED_TO))
                return START_NOT_STICKY
            }
            TunnelActions.ADOPT_SESSIONS -> {
                intent.getStringExtra(TunnelExtras.SESSIONS)?.let(SessionHistory::adopt)
                checkIdle()
                return START_NOT_STICKY
            }
            TunnelActions.RELEASE_HOLD -> {
                // While a switch waits for its answer, the answer decides: a refused one raises again over the hold.
                if (switchAway == null) releaseHold()
                checkIdle()
                return START_NOT_STICKY
            }
            TunnelActions.SWITCH_ANSWERED -> {
                onSwitchAnswered(
                    intent.getLongExtra(TunnelExtras.SWITCH_ATTEMPT, 0L),
                    intent.getBooleanExtra(TunnelExtras.SWITCH_FAILED, false)
                )
                return START_NOT_STICKY
            }
            TunnelActions.STOP -> {
                if (stopIsStale(intent)) return START_NOT_STICKY
                if (engine == null) adoptSystemSession()
                if (engine == null && owner == ServiceOwner.IKEV2) dependencies.stopIkev2Profile(this)
                holdNetworkRulesByHand()
                stopByHuman(intent.getBooleanExtra(TunnelExtras.SWITCHING, false))
                return START_NOT_STICKY
            }
        }
        handedOver = false
        cancelKillTimer()
        val redelivered = (flags and START_FLAG_REDELIVERY) != 0
        val alwaysOnOwner = if (redelivered && upWanted == null && action != SERVICE_INTERFACE) {
            awaitWish(intent)
            null
        } else {
            wishAwaited = null
            takeStart(intent, redelivered)
        }
        goForeground()
        alwaysOnOwner?.let(::passAlwaysOn)
        return START_REDELIVER_INTENT
    }

    /** A start the system delivers again to a new process asks the disk first: a stop by hand may have come between. */
    private fun awaitWish(intent: Intent?) {
        wishAwaited = intent
        mainScope.launch {
            val state = TunnelStateFile.readRetried()
            if (wishAwaited !== intent) return@launch
            wishAwaited = null
            // An unread file may hold a stop by hand, which only always-on outweighs.
            val down = if (state != null) state.upWanted == false else !alwaysOn()
            if (down) {
                Log.i(TAG, "A start delivered again ${if (state == null) "with no state to read" else "after a stop by hand"} leaves the tunnel down")
                checkIdle()
                return@launch
            }
            takeStart(intent, redelivered = true)
        }
    }

    /** The owner always-on goes to once this service is in the foreground, null when it stays here. */
    private fun takeStart(intent: Intent?, redelivered: Boolean): ServiceOwner? {
        val action = intent?.action
        carriedSince = if (state.value in SESSION_UP) 0L else intent?.getLongExtra(TunnelExtras.CONNECTED_SINCE, 0L) ?: 0L
        val received = intent?.extras.receivedConfig(handoff, TunnelExtras.VPN_CONFIG)
        val delivered = (received as? ReceivedConfig.Text)?.text
        val origin = intent?.getStringExtra(TunnelExtras.CONFIG_ORIGIN) ?: delivered?.let(::startOrigin)
        // A start delivered again is a raise of its own: the name is looked up anew.
        val config = if (redelivered) redeliveredConfig(received, origin)?.let(AnsweringAddress::without) else delivered
        val bySelf = redelivered || intent?.getBooleanExtra(TunnelExtras.BY_ITSELF, false) == true
        var alwaysOnOwner: ServiceOwner? = null
        if (!bySelf || state.value !in SESSION_UP) trustUndecided = false
        when {
            received == ReceivedConfig.Lost && config == null -> refuseLostConfig()
            bySelf && state.value !in SESSION_UP && heldByRule(config, intent?.let(StartSender::of), origin) -> Unit
            action == SERVICE_INTERFACE -> alwaysOnOwner = startAlwaysOn()
            intent?.getBooleanExtra(TunnelExtras.AFTER_PERMISSION_CHECK, false) == true ->
                if (consentStillWanted(intent, redelivered)) start(null) else mainHandler.post(::checkIdle)
            else -> {
                if (intent?.getBooleanExtra(TunnelExtras.BY_HAND, false) == true) holdNetworkRulesByHand()
                intent?.getStringExtra(TunnelExtras.SESSIONS)?.let(SessionHistory::adopt)
                if (redelivered && config != null && state.value in SESSION_UP && config != lastConfig.read()) replaceRaised()
                start(config, intent?.let(StartSender::of), origin)
            }
        }
        return alwaysOnOwner
    }

    /** The config kept for this same start, which a live change may have replaced. Another start's is not it. */
    private fun redeliveredConfig(received: ReceivedConfig, origin: String?): String? {
        val kept = lastConfig.document().accepted
        val same = origin != null && kept.origin == origin && TunnelFamily.ofConfig(kept.text)?.owner == owner
        return when (received) {
            is ReceivedConfig.Text -> if (same) kept.text else received.text
            ReceivedConfig.Absent -> null
            ReceivedConfig.Lost -> kept.text.takeIf { same }
        }
    }

    /** The system delivers the starts of a process that is gone again in their order: a later one is the newer word. */
    private fun replaceRaised() {
        Log.i(TAG, "A start delivered again replaces the session an earlier one raised")
        lower()
    }

    private fun restoreConfig(): String? {
        forgetDeleted()
        return lastConfig.restore(::switchStillApplies) { TunnelFamily.ofConfig(it)?.owner == owner }
    }

    /** An unconfirmed switch by a network's rule holds where the rules of the session it left still choose it. */
    private fun switchStillApplies(accepted: String, switching: String): Boolean {
        val here = activeNetworkFingerprint(this) ?: return false
        val (left, target) = try {
            JSONObject(accepted) to JSONObject(switching)
        } catch (e: JSONException) {
            return false
        }
        val leftServer = left.optString("sessionServerId")
        val base = left.optJSONObject("networkBase")?.let { it.optString("sessionServerId") to networkBaseOf(it.optString("config")) }
            ?: (leftServer to networkBaseOf(left))
        val rules = rulesOf(left, left.optJSONArray("networkServers"), base) ?: return false
        val chosen = rules.servers.configFor(here, standingOf(left)) ?: return false
        return try {
            NetworkWay.of(JSONObject(chosen)) == NetworkWay.of(target)
        } catch (e: JSONException) {
            false
        }
    }

    /** A start with no config, never the last accepted one in its place: that is a server nobody chose now. */
    private fun refuseLostConfig() {
        Log.e(TAG, "The config handed to the service did not open")
        start("")
    }

    /**
     * Every raise nobody pressed for asks this first. In a trusted network the tunnel stays down until another one,
     * [text] kept for that return, null being the record's own. A network not known yet is judged once it comes.
     */
    private fun heldByRule(text: String?, sender: StartSender? = null, origin: String? = null): Boolean {
        val config = try {
            JSONObject(text ?: restoreConfig() ?: return false)
        } catch (e: JSONException) {
            return false
        }
        val family = TunnelFamily.of(config.optString("protocol"))
        val trusted = trustedNetworksOf(config)
        if (family?.owner != owner || trusted.isEmpty()) return false
        val here = networkHere()
        trustUndecided = here == null
        if (here == null || here !in trusted || here == overruledOn) return false
        if (alwaysOn()) {
            Log.i(TAG, "A trusted network under always-on: the tunnel comes back")
            return false
        }
        Log.i(TAG, "A trusted network (${here.transport}): the tunnel stays down")
        text?.let { keepStart(it, config, sender, origin) }
        this.family = family
        proxySession = proxyProfileOf(config) != null
        if (sessionId == 0L) sessionId = nextSessionId()
        takeSettings(config)
        forgetReturn()
        downByRule = true
        downOn = here
        // An engine still stopping says itself when it is down.
        if (state.value in SESSION_DOWN) staysDown()
        watchNetwork()
        redrawNotification()
        publishStatus()
        return true
    }

    /** Read from the system where the watcher does not run. */
    private fun networkHere(): NetworkFingerprint? = underlayFingerprint() ?: activeNetworkFingerprint(this)

    /** Null when the session is this service's, otherwise the owner always-on goes to. */
    private fun startAlwaysOn(): ServiceOwner? {
        val text = restoreConfig()
        if (text == null) {
            start(null)
            return null
        }
        val config = try {
            JSONObject(text)
        } catch (e: JSONException) {
            null
        }
        if (config != null && proxyProfileOf(config) != null) {
            sendError("Always-on cannot route a proxy session", ErrorCode.INVALID_CONFIG)
            staysDown()
            return null
        }
        val family = config?.let { TunnelFamily.of(it.optString("protocol")) }
        if (family == null) {
            Log.w(TAG, "Always-on found a config without a family")
            start(text)
            return null
        }
        if (family.owner != owner) return family.owner
        start(text)
        return null
    }

    /** The system started the first service with the VPN action, not the config's owner. */
    private fun passAlwaysOn(target: ServiceOwner) {
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        if (!startOwner(target) {}) {
            Log.e(TAG, "Always-on could not reach ${target.className}; the device is left without the tunnel")
            sendError("Always-on could not start the service of the session", ErrorCode.TUNNEL_ERROR)
        }
        stopService()
    }

    private fun onSystemEvent(event: Intent) {
        if (state.value in SESSION_DOWN && engine == null) adoptSystemSession()
        engine?.onSystemEvent(event)
        checkIdle()
    }

    /** Always-on raises a provisioned profile without this process, and the one that watched it may have died. */
    private fun adoptSystemSession() {
        val text = lastConfig.read()
        val family = TunnelFamily.ofConfig(text) ?: return
        if (family.owner != owner) return
        val candidate = family.engine
        if (!candidate.isSystemTunnel) return
        candidate.initialize(applicationContext, state, ::onEngineError)
        if (!candidate.adoptSystemSession()) return
        Log.i(TAG, "Adopted the system's session")
        sessionId = nextSessionId()
        engine = candidate
        this.family = family
        countsBytes = false
        try {
            val config = JSONObject(text)
            configDigest = config.optString("sessionConfigDigest")
            sessionServerId = config.optString("sessionServerId")
            sessionReading = SessionReading.of(config)
            passedWays = PassedWays.of(config)
        } catch (e: JSONException) {
            configDigest = ""
            sessionServerId = ""
            sessionReading = SessionReading.NONE
        }
        watchNetwork()
    }

    private fun nextSessionId(): Long {
        if (sessionId != 0L) {
            replacedSessions.addLast(sessionId)
            if (replacedSessions.size > REPLACED_SESSIONS_KEPT) replacedSessions.removeFirst()
        }
        return Random.nextLong(1L, Long.MAX_VALUE)
    }

    /** A stop from outside names the session it read. One this process has since replaced is not the one running. */
    private fun stopIsStale(intent: Intent?): Boolean {
        val named = intent?.getLongExtra(TunnelExtras.STOP_SESSION, 0L) ?: 0L
        if (named == 0L || named !in replacedSessions) return false
        Log.i(TAG, "A stop pressed for an earlier session is dropped")
        offerState()
        return true
    }

    private fun onHandedOver(session: Long, to: String?) {
        if (session != sessionId) {
            Log.w(TAG, "A hand-over of an earlier session is dropped")
            checkIdle()
            return
        }
        Log.i(TAG, "The session went to another process")
        passOn()
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_DETACH)
        SessionHistory.cause(SessionEnd.HANDED_OVER)
        to?.let { tellService(it, TunnelActions.ADOPT_SESSIONS) { putExtra(TunnelExtras.SESSIONS, SessionHistory.handedOn()) } }
        lower()
        checkIdle()
    }

    private fun passOn() {
        handedOver = true
        passedOnSession = sessionId
    }

    private fun goForeground() {
        val type = when {
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE ->
                if (proxySession) ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE else ServiceInfo.FOREGROUND_SERVICE_TYPE_SYSTEM_EXEMPTED
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q -> ServiceInfo.FOREGROUND_SERVICE_TYPE_MANIFEST
            else -> 0
        }
        ServiceCompat.startForeground(this, TUNNEL_NOTIFICATION_ID, notification.build(notificationView()), type)
    }

    /** False when the start was refused before anything was raised. */
    private fun start(configText: String?, sender: StartSender? = null, origin: String? = null): Boolean {
        if (state.value in SESSION_UP) {
            take(sender)
            return true
        }
        val restored = configText ?: restoreConfig()
        forgetSwitchAway()
        cancelKillTimer()
        // A session down but not heard of would be hidden by this one, and never closed.
        if (state.value == DISCONNECTING || stopJob?.isActive == true || state.value != heard) {
            dropPendingStart()
            pendingStart = PendingStart(restored, sender, origin)
            return true
        }
        take(sender)
        endPause()
        downByRule = false
        stopAsked = false
        silence.forget()
        generation++
        cancelXrayProbes()
        movedTo = null
        localNetworksBehind = false
        appsBehind = false

        val text = restored ?: return refuseStart("The last config cannot be opened now")
        if (text.isBlank()) return refuseStart("There is no config to start")
        val config = try {
            JSONObject(text)
        } catch (e: JSONException) {
            // Not the parser's message: org.json quotes the text it failed on, keys included.
            sendError("The config does not parse: ${e.javaClass.simpleName}", ErrorCode.INVALID_CONFIG)
            return refuseStart("The config does not parse")
        }
        if (spareRaise?.raised != text) spareRaise = null
        val family = TunnelFamily.of(config.optString("protocol"))
            ?: return refuseStart("The config names no known protocol")
        if (family.owner != owner) return refuseStart("The config belongs to ${family.owner.className}")
        // A refused start raises no session: the file goes on naming the last one, and yields to another service's.
        sessionId = nextSessionId()
        deletedServers = emptySet()
        keepStart(text, config, sender, origin)
        takeConfigPauses()

        val proxy = proxyProfileOf(config)
        proxySession = proxy != null
        pingRoute = PingRoute.of(proxy)
        takeSettings(config)
        waitForNetwork = config.optBoolean("waitForNetwork", false)
        serverRules = rulesOf(config, config.optJSONArray("networkServers"), null)
        downForPortal = false
        dualPath.setMode(dualPathOf(config))
        dualPath.newSession()

        val engine = family.engine
        this.engine = engine
        this.family = family
        toldCeiling = null
        tellMeteredCeiling()
        val system = engine.isSystemTunnel
        if (!system) dependencies.removeIkev2Profile(applicationContext)
        countsBytes = !system
        upWanted = true
        state.set(CONNECTING)

        if (!proxySession && !system && prepare(this) != null) {
            Log.i(TAG, "No VPN consent: asking for it")
            forgetReturn()
            openConsent(family, null)
            staysDown()
            return true
        }
        watchNetwork()
        SessionHistory.begin(sessionServerId, config.optString("sessionContainer"), config.optString("protocol"))
        raise(engine, config, generation)
        return true
    }

    private fun keepStart(text: String, config: JSONObject, sender: StartSender?, origin: String?) {
        val switch = sender?.switchedFrom
        val kept = AnsweringAddress.without(text, config)
        when {
            switch != null -> lastConfig.offerSwitch(kept, switch.attempt, origin ?: startOrigin(text), lastConfig.open())
            kept != lastConfig.offered() || (origin != null && origin != lastConfig.current().origin) -> lastConfig.offer(kept, origin)
        }
    }

    /** What a start and a live change both take. [rulesOf] comes after it, as it reads the server set here. */
    private fun takeSettings(config: JSONObject) {
        configDigest = config.optString("sessionConfigDigest")
        sessionServerId = config.optString("sessionServerId")
        sessionReading = SessionReading.of(config)
        passedWays = PassedWays.of(config)
        circle = ServerCircle.of(config.optJSONArray(ServerCircle.CONFIG_KEY))
        spare = SpareWay.of(config)
        departing = null
        manners = Manners.of(config)
        locationPoint = locationOf(config)
        reconnectOnNetworkChange = config.optBoolean("reconnectOnNetworkChange", true)
        trustedNetworks = trustedNetworksOf(config)
    }

    private fun take(sender: StartSender?) {
        sender ?: return
        sender.handOverFrom?.let {
            handOverFrom = it
            handOverSession = sender.handOverSession
        }
        sender.holdBy?.let { holdBy = it }
        sender.switchedFrom?.let { switchedFrom = it }
    }

    /** A deferred start that will not run lets its sender go as a stop by hand would. A dying service leaves that to the sender's watch. */
    private fun dropPendingStart() {
        wishAwaited = null
        val sender = pendingStart?.sender
        pendingStart = null
        sender ?: return
        val answered = sender.switchedFrom?.takeUnless { destroying }
        answered?.let { tellSwitchAnswer(it, failed = false) }
        sender.holdBy?.takeIf { it != answered?.className }?.let { tellService(it, TunnelActions.RELEASE_HOLD) }
    }

    private fun refuseStart(reason: String): Boolean {
        Log.e(TAG, reason)
        sendError(reason, ErrorCode.INVALID_CONFIG)
        answerSwitch(failed = true)
        releaseHold()
        staysDown()
        return false
    }

    /** Down over down is no change of state, so the file is written here: the sender of the start left its guess there. */
    private fun staysDown() {
        state.set(DISCONNECTED)
        if (!handedOver && !destroying) offerState()
    }

    private fun raise(engine: TunnelEngine, config: JSONObject, session: Int) {
        val previousStop = stopJob
        val kind = secondKind()
        val channelState = channelUse.state.underBudget(dualPath.budgetSpent)
        val off = dualPath.mode == DualPathMode.OFF
        launchRaise(session) {
            previousStop?.join()
            engine.initialize(applicationContext, state, ::onEngineError)
            if (engine.isSystemTunnel) {
                val consent = engine.profileConsent(config)
                if (consent != null) {
                    withContext(Dispatchers.Main) {
                        if (generation == session) {
                            forgetReturn()
                            state.set(DISCONNECTED)
                            family?.let { openConsent(it, consent) }
                        }
                    }
                    return@launchRaise
                }
            }
            val waited = waitForNetwork && awaitOpenNetwork(session)
            engine.inputs.reached = { step -> sessionReached(session, step) }
            if (waited) engine.inputs.reached(SessionStep.NETWORK)
            raisedBlind = !waitForNetwork && !underlay.awaitNetwork(FIRST_NETWORK_WAIT_MILLIS)
            if (raisedBlind) Log.w(TAG, "No network under the tunnel yet: starting on the config's resolvers")
            try {
                startEngine(engine, config, kind, channelState, off)
            } catch (e: Exception) {
                if (!waited || ErrorCode.of(e) != ErrorCode.SERVER_UNRESOLVED) throw e
                Log.w(TAG, "The network just opened does not resolve the server yet: trying once more")
                val stands = withContext(Dispatchers.Main) {
                    delay(LOOKUP_RETRY_MILLIS)
                    generation == session
                }
                if (stands) startEngine(engine, config, kind, channelState, off)
            }
        }
    }

    /** Timed where it is said. A step of a session already replaced goes to nobody. */
    private fun sessionReached(session: Int, step: SessionStep) {
        val at = SystemClock.elapsedRealtime()
        mainHandler.post { if (generation == session) SessionHistory.reached(step, at) }
    }

    /** [work] is given the jobs it comes after. Main thread only. */
    private fun launchRaise(session: Int, work: suspend (before: List<Job>) -> Unit) {
        raises.removeAll { it.isCompleted }
        val before = raises.toList()
        raises += workScope.launch {
            failingOnMain(session) {
                stateHeard()
                work(before)
            }
        }
    }

    /**
     * Returns once [onState] has had the state set on the main thread before this. Work that may set the next one
     * calls it first: the flow tells only the latest, and a state come and gone unheard leaves its effects undone.
     */
    private suspend fun stateHeard() = withContext(Dispatchers.Main) {}

    private suspend fun List<Job>.cancelAndWait() {
        forEach(Job::cancel)
        withTimeoutOrNull(STOP_WAIT_MILLIS) { joinAll() }
    }

    private suspend fun startEngine(
        engine: TunnelEngine,
        config: JSONObject,
        kind: NetworkTransport,
        channelState: SecondChannelState,
        off: Boolean
    ) {
        fillInputs(engine, config)
        sessionRoom = !proxySession && engine.takesSecondChannel(config)
        prepareSizes(engine, kind, channelState, off || !sessionRoom)
        giveUnderlay(engine)
        // A command of the last session already past its check lands on that session's router, not on this one.
        commandScope.launch {}.join()
        if (proxySession) {
            proxyProfileOf(config)?.ensureListenable()
            engine.startProxy(config, ::protect)
        } else {
            engine.startTunnel(config, newBuilder(), ::protect)
        }
    }

    /**
     * True where the session had to wait. The holding interface keeps the apps off a network that opens
     * before the tunnel is up on it, and one refused for a moment is asked for once more.
     */
    private suspend fun awaitOpenNetwork(session: Int): Boolean {
        if (withTimeoutOrNull(FIRST_NETWORK_WAIT_MILLIS) { underlay.awaitOpenNetwork() } != null) return false
        withContext(Dispatchers.Main) {
            if (generation != session || state.value != CONNECTING) return@withContext
            Log.i(TAG, "No network open to the app: the session waits for one")
            val held = holdForWait()
            state.set(WAITING)
            if (held || withTimeoutOrNull(HOLD_RETRY_MILLIS) { underlay.awaitOpenNetwork() } != null) return@withContext
            if (generation == session && state.value == WAITING && !holdForWait()) {
                Log.w(TAG, "No interface holds the apps while the session waits")
            }
        }
        underlay.awaitOpenNetwork()
        withContext(Dispatchers.Main) {
            if (generation == session && state.value == WAITING) state.set(CONNECTING)
        }
        return true
    }

    /** False for a refusal that may pass. Without the consent no network would bring the tunnel up. */
    private fun holdForWait(): Boolean {
        if (!holdable() || switchHold.hold() != null) return true
        if (!vpnConsentGiven(this)) throw CodedException(ErrorCode.PERMISSION_DENIED, "The VPN consent is gone")
        return false
    }

    private fun fillInputs(engine: TunnelEngine, config: JSONObject) {
        val inputs = engine.inputs
        inputs.bindToSecondChannel = { descriptor, channel -> secondChannel.bind(descriptor, channel) }
        inputs.meteredBudgetSpent = { mainHandler.post(::onMeteredBudgetSpent) }
        inputs.proxyProfile = ::requireProxyProfile
        inputs.underlayNetwork = { underlay.snapshot().network }
        inputs.underlayTransport = { underlay.snapshot().capabilities?.let(::transportOf) }
        val upstreams = serverResolvers(config)
        inputs.secureLookup = { host -> lookupServerEncrypted(host, upstreams, underlay.snapshot().families, ::protect) }
        inputs.namedNetworks = { namedNetworks }
        inputs.blockedAppRefused = { app -> mainHandler.post { onBlockedAppRefused(app) } }
        inputs.appsLetThrough = letThrough.current()
    }

    /**
     * The interface is built for one size: the smaller of the two links where a second channel may join. The engine
     * outlives a session, so what it measured of another path goes first.
     */
    private suspend fun prepareSizes(engine: TunnelEngine, kind: NetworkTransport, channelState: SecondChannelState, sole: Boolean) {
        engine.inputs.pathMtu = 0
        val link = underlay.snapshot().linkMtu
        engine.inputs.soleLinkMtu = link
        engine.inputs.secondChannel = channelState
        linkMtuAtRaise = link
        if (sole) {
            engine.inputs.linkMtu = link
            sessionMtu = link
            return
        }
        var other = secondChannel.liveLinkMtu(kind, LIVE_LINK_WAIT_MILLIS)
        if (other > 0) {
            linkSizes.remember(kind, other)
        } else {
            other = linkSizes.of(kind)
            if (other <= 0) {
                other = secondChannel.probeLinkMtu(kind, PROBE_LINK_WAIT_MILLIS)
                linkSizes.remember(kind, other)
            }
        }
        val chosen = listOf(link, other).filter { it > 0 }.minOrNull() ?: 0
        engine.inputs.linkMtu = chosen
        sessionMtu = chosen
    }

    private fun giveUnderlay(engine: TunnelEngine) {
        val snapshot = underlay.snapshot()
        engine.setUnderlayResolvers(snapshot.resolvers)
        engine.setUnderlayAddresses(snapshot.addresses)
    }

    /** Runs [work]. A failure of this session lowers it on the main thread with an error first. */
    private suspend fun failingOnMain(session: Int, work: suspend () -> Unit) {
        try {
            work()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            withContext(Dispatchers.Main) { onRaiseFailure(e, session) }
        }
    }

    private fun onRaiseFailure(failure: Exception, session: Int) {
        if (session != generation) {
            Log.w(TAG, "A raise of an earlier session failed: ${failure.javaClass.simpleName}")
            return
        }
        val message = when (failure) {
            is CodedException -> failure.message ?: failure.code.wire
            is UnknownHostException -> "The server's name was not found"
            is EngineLoadException -> "${failure.message}: ${failure.cause?.message}"
            else -> failure.message ?: failure.javaClass.simpleName
        }
        Log.e(TAG, "The tunnel failed: ${failure.javaClass.simpleName}")
        raises.forEach(Job::cancel)
        engine?.let(::stopEngine)
        SessionHistory.cause(
            SessionEnd.FAILED,
            SessionFailure(ErrorCode.of(failure), FailureStage.ofRaise(failure), systemErrorOf(failure))
        )
        sendError(message, ErrorCode.of(failure))
        state.set(DISCONNECTED)
    }

    private fun stopEngine(engine: TunnelEngine) {
        val raising = raises.toList()
        stopJob = workScope.launch {
            try {
                raising.cancelAndWait()
                engine.stop()
            } catch (e: Exception) {
                Log.e(TAG, "The engine failed to stop: ${e.javaClass.simpleName}")
            }
        }.also(::followStop)
    }

    /** Lowers the session that is up now, without waiting on the engine. */
    private fun lower() {
        dropPendingStart()
        cancelXrayProbes()
        if (state.value == UNKNOWN || state.value == DISCONNECTED || state.value == DISCONNECTING) return
        val engine = engine ?: return
        val counting = countsBytes && state.value == CONNECTED
        generation++
        rebuildRetry?.cancel()
        state.set(DISCONNECTING)
        val raising = raises.toList()
        stopJob = workScope.launch {
            try {
                stateHeard()
                if (counting) {
                    onEngineThread<TunnelStatistics?>("No statistics for the session's history", null) { engine.statistics() }
                        ?.let { SessionHistory.counted(it.rxBytes, it.txBytes) }
                }
                engine.stopMeasuring()
                raising.cancelAndWait()
                engine.stop()
            } catch (e: Exception) {
                Log.e(TAG, "The engine failed to stop: ${e.javaClass.simpleName}")
            }
        }.also(::followStop)
    }

    /**
     * The deadline counts from the session going down, not from the engine's return, as a native stop may never
     * return. It comes round again because a start or a bind meanwhile calls the end of the process off.
     */
    private fun followStop(stop: Job) {
        stop.invokeOnCompletion { mainHandler.post(::launchPendingStart) }
        val stopped = generation
        stopDeadline?.cancel()
        stopDeadline = mainScope.launch {
            while (true) {
                delay(STOP_DEADLINE_MILLIS)
                val hangs = stop.isActive || (generation == stopped && state.value == DISCONNECTING)
                if (destroying || !hangs) return@launch
                Log.e(TAG, "The engine did not stop in time")
                stopService()
            }
        }
    }

    /** To come back later. A refusal in its place has the service switched away from raise its session again. */
    private fun stopForReturn() {
        answerSwitch(failed = false)
        stopPlainly()
    }

    private fun stopPlainly() {
        spareRaise = null
        releaseHold()
        lower()
    }

    /** A proxy session has no interface, and a system tunnel's is the system's. */
    private fun holdable(): Boolean = !proxySession && engine?.isSystemTunnel != true

    private fun stopForSwitch() {
        if (holdable() && (state.value in SESSION_UP || switchHold.isHeld)) {
            switchHold.hold()?.let { run ->
                holdDeadline?.cancel()
                holdDeadline = mainScope.launch {
                    delay(HOLD_DEADLINE_MILLIS)
                    if (switchHold.expire(run)) {
                        Log.w(TAG, "Nobody took the session over in time: the holding interface is closed")
                        checkIdle()
                    }
                }
            }
        }
        lower()
        switchStopGeneration = generation
    }

    private fun stopByHuman(switching: Boolean) {
        SessionHistory.cause(if (switching) SessionEnd.SWITCHED else SessionEnd.STOPPED)
        // A switch hands the wish to the session it starts.
        if (!switching) wantDown()
        consentAttempt.forget()
        downByRule = false
        downForPortal = false
        forgetReturn()
        stopAsked = true
        spareRaise = null
        endPause()
        answerSwitch(failed = false)
        // A switching stop leaves the new owner to the start that follows it, which this one could overtake.
        if (!switching) movedTo?.let { tellService(it.className, TunnelActions.STOP) }
        forgetSwitchAway()
        if (switching) {
            stopForSwitch()
        } else {
            releaseHold()
            lower()
        }
        if (state.value in SESSION_DOWN) {
            publishStatus()
            checkIdle()
        }
    }

    private fun launchPendingStart() {
        if (destroying) return
        val pending = pendingStart ?: return
        if (stopJob?.isActive == true || state.value != DISCONNECTED) return
        pendingStart = null
        if (start(pending.text, pending.sender, pending.origin)) return
        if (returnOwed) onReturnRefused()
        if (!downByRule && !returnOwed) unwatch()
    }

    private fun releaseHold() {
        holdDeadline?.cancel()
        holdDeadline = null
        switchHold.release()
        holdBy?.let { tellService(it, TunnelActions.RELEASE_HOLD) }
        holdBy = null
    }

    private fun openHolding(): Closeable? = try {
        val config = try {
            JSONObject(lastConfig.read())
        } catch (e: JSONException) {
            null
        }
        val spec = holdingConfigOf(config, packageName)
        SystemInterfaceBuilder(Builder()).establishHolding(spec, appName()).also {
            if (it == null) Log.w(TAG, "No holding interface: the consent is gone")
        }
    } catch (e: Exception) {
        Log.e(TAG, "The holding interface failed: ${e.javaClass.simpleName}")
        null
    }

    private fun tellService(className: String, action: String, extras: Intent.() -> Unit = {}) {
        val target = ServiceOwner.ofClassName(className) ?: return
        if (target == owner) return
        try {
            startService(Intent(this, target.serviceClass).setAction(action).apply(extras))
        } catch (e: RuntimeException) {
            Log.e(TAG, "${target.className} could not be told: ${e.javaClass.simpleName}")
        }
    }

    private fun openConsent(family: TunnelFamily, systemConsent: Intent?) {
        val intent = Intent()
            .setComponent(ComponentName(packageName, CONSENT_ACTIVITY))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            .putExtra(TunnelExtras.PROTOCOL, family)
            .putExtra(TunnelExtras.CONSENT_ATTEMPT, consentAttempt.ask())
        systemConsent?.let { intent.putExtra(TunnelExtras.SYSTEM_CONSENT, it) }
        try {
            startActivity(intent)
        } catch (e: RuntimeException) {
            Log.e(TAG, "The consent screen did not open: ${e.javaClass.simpleName}")
        }
    }

    /** A consent the tile asked for names no attempt and is a fresh request. */
    private fun consentStillWanted(intent: Intent, redelivered: Boolean): Boolean {
        val attempt = intent.getLongExtra(TunnelExtras.CONSENT_ATTEMPT, 0L)
        if (attempt == 0L || consentAttempt.take(attempt, redelivered)) return true
        Log.i(TAG, "A consent given after a stop by hand leaves the tunnel down")
        return false
    }

    private fun newBuilder() = SystemInterfaceBuilder(Builder())

    private fun onState(now: TunnelState) {
        heard = now
        when (now) {
            CONNECTED -> {
                SessionHistory.connected()
                if (engine?.hasHandshake == true && family != TunnelFamily.LOCAL) {
                    SessionHistory.reached(SessionStep.ANSWERED, SystemClock.elapsedRealtime())
                }
            }
            DISCONNECTED -> if (SessionHistory.close()) {
                clients.sendAll(ServiceEvent.SESSION_CLOSED) { Bundle().apply { putString(ChannelKeys.SESSIONS, SessionHistory.toJson()) } }
            }
            else -> Unit
        }
        if (now == CONNECTED && connectedSince == 0L) {
            val clock = SystemClock.elapsedRealtime()
            connectedSince = carriedSince.takeIf { it in 1..clock } ?: clock
            connectedAtWall = System.currentTimeMillis() - (clock - connectedSince)
            carriedSince = 0L
        }
        if (!handedOver && !destroying) {
            redrawNotification()
            offerState()
            publishStatus()
        }
        if (destroying) return
        when (now) {
            CONNECTED -> onConnected()
            DISCONNECTED -> onDown(disconnected = true)
            DISCONNECTING -> onDown(disconnected = false)
            RECONNECTING -> {
                startRaiseClock()
                startSpareClock()
                stopMeters()
                updateStatistics()
            }
            CONNECTING -> {
                startRaiseClock()
                startSpareClock()
            }
            WAITING -> stopRaiseClock(carrying = false)
            UNKNOWN -> Unit
        }
    }

    private fun onConnected() {
        forgetReturn()
        spareRaise = null
        stopSpareClock()
        lastConfig.confirmSwitch()
        answerSwitch(failed = false)
        releaseHold()
        handOverFrom?.let { from ->
            val session = handOverSession
            tellService(from, TunnelActions.HANDED_OVER) {
                putExtra(TunnelExtras.HAND_OVER_SESSION, session)
                putExtra(TunnelExtras.HANDED_TO, owner.className)
            }
        }
        handOverFrom = null
        stopRaiseClock(carrying = true)
        watchNetwork()
        decideSecondChannel()
        val fingerprint = underlayFingerprint()
        command(session = true) { it.underlayNetworkIs(fingerprint) }
        startHealth()
        updateStatistics()
        restartMeters()
        measurePath()
        checkInterface()
        startLocation()
        if (firstNetworkOwed) takeFirstNetwork()
        if (linkSizeOwed) onLinkSizeChanged()
        // The watcher tells only a change, and a portal it told while the session was raised is not told again.
        if (reachability.answer == Reachability.PORTAL) onReachability(Reachability.PORTAL)
    }

    private fun onDown(disconnected: Boolean) {
        stopSpareClock()
        if (disconnected && generation != switchStopGeneration) {
            answerSwitch(failed = true)
            // Under the same hold: the way left is no worse than none.
            spareRaise?.let { pendingStart = PendingStart(it.left, null, null) } ?: releaseHold()
            spareRaise = null
        }
        if (disconnected) {
            handOverFrom = null
            handOverSession = 0L
            connectedSince = 0L
            connectedAtWall = 0L
            linkMtuAtRaise = 0
            sessionMtu = 0
            firstNetworkOwed = false
            linkSizeOwed = false
            interfaceOwed = false
            moveOwed = false
            pathOwed = false
        }
        stopHealth()
        wakeJob?.cancel()
        stopRaiseClock(carrying = false)
        releaseSecondChannel(noRoom = false)
        if (disconnected) holdClock.reset()
        if (disconnected) retryReturn()
        if (!downByRule && !returnOwed && pendingStart == null && overruledOn == null) unwatch()
        stopMeters()
        updateStatistics()
        stopLocation()
        if (disconnected) {
            launchPendingStart()
            checkIdle()
        }
    }

    /** Written now: a session already down changes no state that would write it. */
    private fun wantDown() {
        upWanted = false
        if (!handedOver && !destroying) offerState()
    }

    private fun offerState() {
        val document = stateDocument()
        offeredGuard = document.alwaysOn to document.lockdown
        stateWriter.offer(document)
    }

    /** The system's VPN settings change always-on and lockdown without a word, so what asks for them brings the file along. */
    private fun followSystemGuard() {
        val offered = offeredGuard ?: return
        if (handedOver || destroying || offered == readAlwaysOn() to readLockdown()) return
        offerState()
    }

    private fun stateDocument(): TunnelStateDocument {
        return TunnelStateDocument(
            state = state.value,
            serverName = manners.serverName.ifEmpty { null },
            family = family,
            alwaysOn = readAlwaysOn(),
            lockdown = readLockdown(),
            anonymous = manners.anonymous,
            proxy = proxySession,
            session = sessionId,
            upWanted = upWanted,
            connectedSince = if (state.value == CONNECTED) connectedSince else 0L,
            pausedUntil = pause?.deadline ?: 0L,
            serverId = sessionServerId.ifEmpty { null },
            country = manners.country.ifEmpty { null },
            servers = widgetServers()
        )
    }

    private fun widgetServers(): List<WidgetServer> {
        if (sessionServerId.isEmpty()) return emptyList()
        val raised = WidgetServer(sessionServerId, manners.serverName, manners.country.ifEmpty { null }, family)
        return listOf(raised) + circle?.allAfter(sessionServerId).orEmpty().map { it.server }
    }

    private suspend fun writeState(document: TunnelStateDocument): Boolean {
        val passedOn = passedOnSession != 0L && document.session == passedOnSession
        when (TunnelStateFile.writeSession(document, claimed = claimedSession == document.session, passedOn = passedOn)) {
            SessionWrite.FAILED -> return false
            SessionWrite.TAKEN_OVER -> {
                Log.i(TAG, "The state file belongs to the session that took over; this one stops writing it")
                return true
            }
            SessionWrite.WRITTEN -> claimedSession = document.session
        }
        try {
            dependencies.externalState(applicationContext, document.state)
        } catch (e: RuntimeException) {
            Log.e(TAG, "The external state was not sent: ${e.javaClass.simpleName}")
        }
        return true
    }

    private fun alwaysOn(): Boolean = readAlwaysOn() == true

    /** Null where it cannot be read, which is not «off». */
    private fun readAlwaysOn(): Boolean? {
        alwaysOnForTest?.let { return it }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        return try {
            isAlwaysOn
        } catch (e: RuntimeException) {
            Log.w(TAG, "Always-on cannot be read: ${e.javaClass.simpleName}")
            null
        }
    }

    private fun readLockdown(): Boolean? {
        lockdownForTest?.let { return it }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        return try {
            isLockdownEnabled
        } catch (e: RuntimeException) {
            Log.w(TAG, "Lockdown cannot be read: ${e.javaClass.simpleName}")
            null
        }
    }

    /** The one predicate of every reason to live. A copy of it is where a new reason gets forgotten. */
    private fun checkIdle() {
        if (destroying) return
        val idle = pendingStart == null && wishAwaited == null && !switchHold.isHeld && switchAway == null && !bound && pause == null &&
            !downByRule && !downForPortal && !returnOwed && (forgetRetry == null || deletedServers.isEmpty()) && state.value in SESSION_DOWN
        if (idle) stopService()
    }

    private fun stopService() {
        if (!stopSelfResult(lastStartId)) return
        armKillTimer(KILL_AFTER_STOP_MILLIS)
    }

    private fun armKillTimer(millis: Long) {
        cancelKillTimer()
        val timer = Runnable {
            killTimer = null
            if (teardownDone || births.get() != birth) return@Runnable
            Log.e(TAG, "The service did not stop in time: ending the process")
            Log.flush()
            killProcess()
        }
        killTimer = timer
        mainHandler.postDelayed(timer, millis.coerceAtLeast(0L))
    }

    private fun cancelKillTimer() {
        killTimer?.let(mainHandler::removeCallbacks)
        killTimer = null
    }

    private fun onMessage(message: Message) {
        val action = ServiceAction.of(message.what)
        if (action == null) {
            Log.w(TAG, "An unknown action ${message.what} is skipped")
            return
        }
        val data = message.data ?: Bundle()
        val replyTo: Messenger? = message.replyTo
        when (action) {
            ServiceAction.REGISTER_CLIENT -> replyTo?.let {
                clients.add(data.getString(ChannelKeys.CLIENT_NAME).orEmpty(), it)
            }
            ServiceAction.UNREGISTER_CLIENT -> replyTo?.let(clients::remove)
            ServiceAction.CONNECT -> {
                if (data.getBoolean(ChannelKeys.BY_HAND)) holdNetworkRulesByHand()
                when (val received = data.receivedConfig(handoff)) {
                    is ReceivedConfig.Text -> start(received.text)
                    ReceivedConfig.Absent -> start(null)
                    ReceivedConfig.Lost -> refuseLostConfig()
                }
            }
            ServiceAction.DISCONNECT -> {
                holdNetworkRulesByHand()
                stopByHuman(data.getBoolean(ChannelKeys.SWITCHING))
            }
            ServiceAction.REQUEST_STATUS -> {
                replyTo?.let { clients.answer(it, ServiceEvent.STATUS, statusBundle()) }
                followSystemGuard()
            }
            ServiceAction.NOTIFICATION_PERMISSION_GRANTED -> onNotificationsAllowed()
            ServiceAction.SET_SAVE_LOGS ->
                Log.followSaving(
                    data.getBoolean(ChannelKeys.SAVE_LOGS),
                    data.getLong(ChannelKeys.SAVE_LOGS_UNTIL),
                    data.getLong(ChannelKeys.SAVE_LOGS_LIMIT)
                )
            ServiceAction.SEND_STATISTICS -> replyTo?.let {
                val changed = if (data.getBoolean(ChannelKeys.SEND_STATISTICS)) statisticsFor.add(it) else statisticsFor.remove(it)
                if (changed) updateStatistics()
            }
            ServiceAction.PAUSE -> startPause(data.getLong(ChannelKeys.PAUSED_UNTIL))
            ServiceAction.RESUME -> resumeFromPause(byHand = true)
            ServiceAction.PORT_HOPPING -> {
                hopBand = HopBand.of(data.getIntArray(ChannelKeys.PORT_HOPPING))
                given = given.copy(hopping = given.hopping + 1)
                takeHopBand(setOf(sessionServerId))
            }
            ServiceAction.DUAL_PATH -> {
                given = given.copy(dualPath = given.dualPath + 1)
                setDualPathMode(DualPathMode.of(data.getString(ChannelKeys.DUAL_PATH)))
                keepDualPath()
            }
            ServiceAction.TRAFFIC_COVER -> {
                val cover = TrafficCover.of(
                    data.getString(ChannelKeys.TRAFFIC_COVER_MODE),
                    data.getIntArray(ChannelKeys.TRAFFIC_COVER),
                    data.getString(ChannelKeys.TRAFFIC_COVER_TARGETS)
                )
                command(session = true) { it.setTrafficCover(cover) }
            }
            ServiceAction.FORGET_AUTO_BYPASS -> {
                val name = data.getString(ChannelKeys.AUTO_BYPASS_NAME)
                command(session = false) { it.forgetBypassName(name) }
                forgetKeptBypass(name)
            }
            ServiceAction.RETRY_SECOND_CHANNEL -> command(session = false) { it.retrySecondChannel() }
            ServiceAction.EXPLAIN_ROUTE -> replyTo?.let { explainRoute(data, it) }
            ServiceAction.PROBE_XRAY -> replyTo?.let { probeXray(data, it) }
            ServiceAction.CANCEL_XRAY_PROBE -> replyTo?.let {
                xrayProbes[it to data.getInt(ChannelKeys.PROBE_REQUEST)]?.cancel()
            }
            ServiceAction.PROBE_RESOLVER -> replyTo?.let { probeResolver(data, it) }
            ServiceAction.CHECK_RESOLVER -> replyTo?.let { checkResolver(data, it) }
            ServiceAction.RECENT_NAMES -> replyTo?.let { recentNames(data, it) }
            ServiceAction.COMPARE_RESOLVERS -> replyTo?.let { compareResolvers(data, it) }
            ServiceAction.RECONFIGURE -> replyTo?.let { reconfigure(data, it) }
            ServiceAction.ADMIT_PROXY_GUEST -> replyTo?.let { admitProxyGuest(data, it) }
            ServiceAction.REVOKE_PROXY_GUEST -> replyTo?.let { revokeProxyGuest(data, it) }
            ServiceAction.HOLD_NETWORK_RULES -> holdNetworkRulesByHand()
            ServiceAction.FORGET_SERVERS -> forgetServers(data.getStringArrayList(ChannelKeys.SERVER_IDS).orEmpty().toSet())
            ServiceAction.HIDE_SERVER_NAME -> hideServerName(data.getBoolean(ChannelKeys.SERVER_NAME_HIDDEN))
            ServiceAction.NETWORK_SERVERS -> {
                val handed = data.receivedConfig(handoff, ChannelKeys.NETWORK_SERVERS) as? ReceivedConfig.Text
                val taken = replaceNetworkServers(handed?.text)
                replyTo?.let {
                    val answer = ServiceQuestion.NETWORK_SERVERS.reply(data).apply { putBoolean(ChannelKeys.NETWORK_SERVERS_TAKEN, taken) }
                    clients.answer(it, ServiceEvent.NETWORK_SERVERS_TAKEN, answer)
                }
            }
            ServiceAction.SERVER_CIRCLE -> {
                val taken = replaceServerCircle(data.getString(ChannelKeys.SERVER_CIRCLE))
                replyTo?.let {
                    val answer = ServiceQuestion.SERVER_CIRCLE.reply(data).apply { putBoolean(ChannelKeys.SERVER_CIRCLE_TAKEN, taken) }
                    clients.answer(it, ServiceEvent.SERVER_CIRCLE_TAKEN, answer)
                }
            }
            ServiceAction.FORGET_APPS_LET_THROUGH -> {
                val taken = data.getBundle(ChannelKeys.APPS_LET_THROUGH) ?: Bundle()
                letThrough.taken(taken.keySet().associateWith { taken.getLong(it) })
                tellLetThrough()
            }
            ServiceAction.RECENT_SESSIONS -> replyTo?.let {
                val answer = ServiceQuestion.SESSIONS.reply(data).apply { putString(ChannelKeys.SESSIONS, SessionHistory.toJson()) }
                clients.answer(it, ServiceEvent.SESSIONS_READ, answer)
            }
        }
    }

    private fun statusBundle(): Bundle {
        val now = state.value
        val up = now == CONNECTED
        val down = now in SESSION_DOWN
        val engine = engine
        return Bundle().apply {
            now.putInto(this)
            putLong(ChannelKeys.CONNECTED_FOR, if (up && connectedSince > 0L) SystemClock.elapsedRealtime() - connectedSince else 0L)
            putLong(ChannelKeys.PAUSE_LEFT, pause?.leftMillis()?.coerceAtLeast(1L) ?: 0L)
            putString(ChannelKeys.PROXY_LISTENING, if (proxySession) engine?.proxyAddress.orEmpty() else "")
            putInt(ChannelKeys.PROXY_CLIENTS, proxyClients())
            engine?.takeIf { proxySession }?.proxyGuests?.let { guests ->
                putStringArray(ChannelKeys.PROXY_GUEST_IDS, guests.map { it.id }.toTypedArray())
                putLongArray(ChannelKeys.PROXY_GUEST_ENDS, guests.map { it.until }.toLongArray())
                putBooleanArray(ChannelKeys.PROXY_GUEST_LOCAL, guests.map { it.localNetwork }.toBooleanArray())
            }
            readAlwaysOn()?.let { putBoolean(ChannelKeys.ALWAYS_ON, it) }
            readLockdown()?.let { putBoolean(ChannelKeys.LOCKDOWN, it) }
            putBoolean(ChannelKeys.DOWN_BY_RULE, downByRule)
            putBoolean(ChannelKeys.DOWN_FOR_PORTAL, downForPortal)
            putString(ChannelKeys.SESSION_SERVER_ID, if (down) "" else sessionServerId)
            putString(ChannelKeys.SESSION_NAME, if (down) "" else manners.serverName)
            val base = if (down) null else baseLeft()
            putString(ChannelKeys.SESSION_BASE_SERVER_ID, base?.serverId.orEmpty())
            putString(ChannelKeys.SESSION_BASE_CONTAINER, base?.container.orEmpty())
            (if (down) SessionReading.NONE else sessionReading).putInto(this)
            putBoolean(ChannelKeys.STOP_ASKED, stopAsked && now == DISCONNECTED)
            putBoolean(ChannelKeys.UNANSWERED, up && silence.unanswered)
            putBoolean(ChannelKeys.STARVED, up && starvedWatch.starving)
            putBoolean(ChannelKeys.LOCAL_NETWORKS_BEHIND, up && localNetworksBehind && engine?.localNetworksMoved() == true)
            putBoolean(ChannelKeys.APPS_BEHIND, up && appsBehind && engine?.missingAppArrived() == true)
            putString(ChannelKeys.CONFIG_DIGEST, if (down) "" else configDigest)
            putLong(ChannelKeys.SESSION_ID, if (down) 0L else sessionId)
            putString(ChannelKeys.SESSION_MOVED_TO, movedTo?.className.orEmpty())
            putBundle(ChannelKeys.APPS_LET_THROUGH, Bundle().apply { letThrough.untaken().forEach(::putLong) })
        }
    }

    private fun onBlockedAppRefused(app: String) {
        if (!manners.refusalNotices || !refusalNotice.enabled()) return
        refusalNotice.refused(app, owner.className, manners.hiddenOnLockScreen)
    }

    private fun letAppThrough(app: String) {
        val until = System.currentTimeMillis() + LET_THROUGH_MILLIS
        Log.i(TAG, "A blocked app is let through from its notice")
        letThrough.grant(app, until)
        tellLetThrough()
        refusalNotice.letThrough(app, until, manners.hiddenOnLockScreen)
    }

    /** To the engine, which lets the apps through, and to the client, which takes them into its settings. */
    private fun tellLetThrough() {
        engine?.inputs?.appsLetThrough = letThrough.current()
        publishStatus()
    }

    /** A config from the client carries the pauses it took. */
    private fun takeConfigPauses() {
        letThrough.configTaken()
        engine?.inputs?.appsLetThrough = letThrough.current()
    }

    private fun proxyClients(): Int = engine?.takeIf { proxySession }?.proxyClients ?: -1

    private fun publishStatus() {
        if (handedOver && movedTo == null) return
        toldProxyClients = proxyClients()
        clients.sendAll(ServiceEvent.STATUS_CHANGED, ::statusBundle)
    }

    /** Errors go to every client. One from an engine thread is brought to the main thread first. */
    private fun sendError(message: String, code: ErrorCode) {
        clients.sendAll(ServiceEvent.ERROR) {
            Bundle().apply {
                putString(ChannelKeys.ERROR, message)
                putString(ChannelKeys.ERROR_CODE, code.wire)
            }
        }
    }

    private fun onEngineError(failure: EngineFailure) {
        mainHandler.post {
            SessionHistory.cause(SessionEnd.FAILED, SessionFailure(failure.code, failure.stage, failure.systemError))
            sendError(failure.message, failure.code)
        }
    }

    /** Asked off the main thread, answered from it, to the number the question came with. */
    private fun ask(
        replyTo: Messenger,
        question: ServiceQuestion,
        work: suspend () -> Bundle
    ) {
        workScope.launch {
            val answer = work()
            withContext(Dispatchers.Main) { clients.answer(replyTo, question.answer, answer) }
        }
    }

    /**
     * Asks the connected engine through [work], which fills the reply. With no engine connected the
     * reply goes back at once as it is. What [work] needs of the question is read before this.
     */
    private fun askEngine(
        data: Bundle,
        replyTo: Messenger,
        question: ServiceQuestion,
        work: suspend (engine: TunnelEngine, reply: Bundle) -> Unit
    ) {
        val reply = question.reply(data)
        val engine = engine.takeIf { state.value == CONNECTED }
        if (engine == null) {
            clients.answer(replyTo, question.answer, reply)
            return
        }
        ask(replyTo, question) {
            work(engine, reply)
            reply
        }
    }

    private fun explainRoute(data: Bundle, replyTo: Messenger) {
        val name = data.getString(ChannelKeys.ROUTE_NAME).orEmpty()
        val addresses = data.getStringArrayList(ChannelKeys.ROUTE_ADDRESSES).orEmpty()
        val app = data.getString(ChannelKeys.ROUTE_APP)
        askEngine(data, replyTo, ServiceQuestion.ROUTE) { engine, reply ->
            try {
                engine.explainRoute(name, addresses, app)?.let { reply.putString(ChannelKeys.ROUTE_ANSWER, it) }
            } catch (e: Exception) {
                Log.w(TAG, "A route was not explained: ${e.javaClass.simpleName}")
                reply.putString(ChannelKeys.ERROR, e.message ?: e.javaClass.simpleName)
            }
        }
    }

    private fun probeXray(data: Bundle, replyTo: Messenger) {
        val reply = ServiceQuestion.XRAY.reply(data)
        val xray = family == TunnelFamily.XRAY || family == TunnelFamily.SSXRAY
        if (state.value != CONNECTED || !xray) {
            reply.putString(ChannelKeys.ERROR, IllegalStateException::class.java.simpleName)
            clients.answer(replyTo, ServiceQuestion.XRAY.answer, reply)
            return
        }
        val asked = XrayProbeRequest.of(data)
        val key = replyTo to data.getInt(ChannelKeys.PROBE_REQUEST)
        val probe = try {
            SessionProbe(dependencies.xrayProbe(applicationContext))
        } catch (e: Exception) {
            Log.w(TAG, "The XRay probe did not open: ${e.javaClass.simpleName}")
            reply.putString(ChannelKeys.ERROR, e.javaClass.simpleName)
            clients.answer(replyTo, ServiceQuestion.XRAY.answer, reply)
            return
        }
        xrayProbes[key] = probe
        ask(replyTo, ServiceQuestion.XRAY) {
            val answers = try {
                probe.run(asked)
            } catch (e: Exception) {
                if (!probe.cancelled) Log.w(TAG, "The XRay probe failed: ${e.javaClass.simpleName}")
                reply.putString(ChannelKeys.ERROR, e.javaClass.simpleName)
                null
            } finally {
                xrayProbes.remove(key, probe)
                probe.close()
            }
            when {
                // Cut short, every entrance reads as silent: not answers to give.
                probe.cancelled -> reply.putString(ChannelKeys.ERROR, XRAY_PROBE_CANCELLED)
                answers != null -> reply.putString(ChannelKeys.PROBE_ANSWERS, answers)
            }
            reply
        }
    }

    private fun cancelXrayProbes() = xrayProbes.values.forEach(SessionProbe::cancel)

    private fun probeResolver(data: Bundle, replyTo: Messenger) {
        val address = data.getString(ChannelKeys.RESOLVER_ADDRESS).orEmpty()
        val datagram = data.getBoolean(ChannelKeys.RESOLVER_DATAGRAM)
        askEngine(data, replyTo, ServiceQuestion.RESOLVER) { engine, reply ->
            try {
                engine.resolverAnswers(address, datagram)?.let { reply.putBoolean(ChannelKeys.RESOLVER_ANSWERED, it) }
            } catch (e: Exception) {
                Log.w(TAG, "A resolver probe failed: ${e.javaClass.simpleName}")
            }
        }
    }

    private fun checkResolver(data: Bundle, replyTo: Messenger) {
        val address = data.getString(ChannelKeys.RESOLVER_CHECK_ADDRESS).orEmpty()
        val transport = data.getString(ChannelKeys.RESOLVER_CHECK_TRANSPORT).orEmpty()
        askEngine(data, replyTo, ServiceQuestion.RESOLVER_CHECK) { engine, reply ->
            try {
                engine.checkResolver(address, transport)?.let { reply.putString(ChannelKeys.RESOLVER_VERDICT, it) }
            } catch (e: Exception) {
                Log.w(TAG, "A resolver was not checked: ${e.javaClass.simpleName}")
            }
        }
    }

    private fun admitProxyGuest(data: Bundle, replyTo: Messenger) {
        val millis = data.getLong(ChannelKeys.PROXY_GUEST_MILLIS)
        val guest = ProxyGuest(
            data.getString(ChannelKeys.PROXY_GUEST_ID).orEmpty(),
            data.getString(ChannelKeys.PROXY_GUEST_USER).orEmpty(),
            data.getString(ChannelKeys.PROXY_GUEST_PASSWORD).orEmpty(),
            if (millis > 0L) System.currentTimeMillis() + millis else 0L,
            data.getBoolean(ChannelKeys.PROXY_GUEST_LOCAL_NETWORK)
        )
        changeGuests(data, replyTo, ServiceQuestion.PROXY_GUEST) { it.admitProxyGuest(guest) }
    }

    private fun revokeProxyGuest(data: Bundle, replyTo: Messenger) {
        val id = data.getString(ChannelKeys.PROXY_GUEST_ID).orEmpty()
        changeGuests(data, replyTo, ServiceQuestion.PROXY_GUEST_END) { it.revokeProxyGuest(id) }
    }

    /** The status goes out before the answer, so the window that asked already sees the change. */
    private fun changeGuests(data: Bundle, replyTo: Messenger, question: ServiceQuestion, change: (TunnelEngine) -> Boolean) =
        askEngine(data, replyTo, question) { engine, reply ->
            val taken = change(engine)
            reply.putBoolean(ChannelKeys.PROXY_GUEST_TAKEN, taken)
            if (taken) withContext(Dispatchers.Main) { publishStatus() }
        }

    private fun recentNames(data: Bundle, replyTo: Messenger) {
        askEngine(data, replyTo, ServiceQuestion.NAMES) { engine, reply ->
            try {
                engine.recentNames()?.let { reply.putStringArrayList(ChannelKeys.NAMES, ArrayList(it)) }
            } catch (e: Exception) {
                Log.w(TAG, "The recent names were not read: ${e.javaClass.simpleName}")
            }
        }
    }

    private fun compareResolvers(data: Bundle, replyTo: Messenger) {
        val name = data.getString(ChannelKeys.COMPARE_NAME).orEmpty()
        val tunnelResolver = data.getString(ChannelKeys.COMPARE_RESOLVER).orEmpty()
        val networkResolver = underlay.snapshot().resolvers.firstOrNull()?.hostAddress.orEmpty()
        val lookups = dependencies
        askEngine(data, replyTo, ServiceQuestion.COMPARE) { engine, reply ->
            try {
                coroutineScope {
                    val throughTunnel = async { engine.askThroughTunnel(name, tunnelResolver) }
                    val pastTunnel = async { lookups.lookupPastTunnel(name, networkResolver, ::protect) }
                    val tunnel = throughTunnel.await()
                    val network = pastTunnel.await()
                    if (tunnel != null) {
                        val answer = JSONObject()
                            .put("tunnel", JSONTokener(tunnel).nextValue())
                            .put("network", JSONTokener(network).nextValue())
                        reply.putString(ChannelKeys.COMPARE_ANSWER, answer.toString())
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Log.w(TAG, "The resolvers were not compared: ${e.javaClass.simpleName}")
            }
        }
    }

    private fun reconfigure(data: Bundle, replyTo: Messenger) {
        val reply = ServiceQuestion.RECONFIGURE.reply(data)
        val text = (data.receivedConfig(handoff, ChannelKeys.RECONFIGURE_CONFIG) as? ReceivedConfig.Text)?.text.orEmpty()
        val config = try {
            JSONObject(text)
        } catch (e: JSONException) {
            null
        }
        val asked = data.getLong(ChannelKeys.SESSION_ID)
        if (asked != 0L && asked != sessionId) {
            Log.i(TAG, "A change meant for another session is dropped")
            answerReconfigure(replyTo, reply, LiveAnswer.UNKNOWN)
            return
        }
        if (downByRule && state.value == DISCONNECTED && config != null) {
            val taken = holdChange(text, config)
            answerReconfigure(replyTo, reply, LiveAnswer(taken))
            if (taken) judgeHeldChange()
            return
        }
        if (state.value != CONNECTED || config == null) {
            answerReconfigure(replyTo, reply, LiveAnswer.UNKNOWN)
            return
        }
        // The session it was asked of: one the change waited for the lock past is another.
        val session = generation
        mainScope.launch {
            val answer = applyLive(text, config, session)
            answerReconfigure(replyTo, reply, answer)
            if (answer.applied) lowerIfTrusted()
        }
    }

    /** Marking the network the session stands on trusted lowers it at once, as arriving there would. */
    private fun lowerIfTrusted() {
        val here = underlayFingerprint() ?: return
        if (here in trustedNetworks) lowerByRule(here)
    }

    /** Out of sight of every network is not off the one that lowered the session. The hold stands while its rule does. */
    private fun judgeHeldChange() {
        if (underlayFingerprint() == null && downOn in trustedNetworks) return
        trustDecides()
    }

    /** A tunnel the trusted networks hold down has no engine: the change waits in the record the return raises. */
    private fun holdChange(text: String, config: JSONObject): Boolean {
        if (TunnelFamily.of(config.optString("protocol"))?.owner != owner) return false
        lastConfig.offer(text)
        trustedNetworks = trustedNetworksOf(config)
        takeConfigPauses()
        return true
    }

    private fun answerReconfigure(replyTo: Messenger, reply: Bundle, answer: LiveAnswer) {
        reply.putBoolean(ChannelKeys.RECONFIGURED, answer.applied)
        reply.putBoolean(ChannelKeys.RECONFIGURE_FLOWS_DROPPED, answer.flowsDropped)
        answer.waitsFor?.let { reply.putString(ChannelKeys.RECONFIGURE_WAITS_FOR, it) }
        clients.answer(replyTo, ServiceQuestion.RECONFIGURE.answer, reply)
    }

    /** One change at a time, from the engine's call to the record of its digest, so a late one cannot land over the next. */
    private suspend fun applyLive(text: String, config: JSONObject, session: Int): LiveAnswer = editLock.withLock {
        val engine = engine
        if (engine == null || generation != session || state.value !in setOf(CONNECTED, RECONNECTING)) {
            return@withLock LiveAnswer.UNKNOWN
        }
        val before = given
        val server = config.optString("sessionServerId")
        val moved = server != sessionServerId
        val formerWay = sessionWay()
        val measured = engine.pathMeasured
        // A size still being measured is of the way to the server left.
        if (moved) pathRevision++
        val answer = onEngineThread("The engine did not take the change", LiveAnswer.UNKNOWN) {
            engine.applyConfig(config, ::newBuilder, ::protect)
        }
        if (generation == session && (moved || measured && !engine.pathMeasured)) measurePath(again = true)
        if (!answer.applied) return@withLock answer
        if (generation != session || state.value !in setOf(CONNECTED, RECONNECTING)) return@withLock LiveAnswer.UNKNOWN
        takeConfigPauses()
        val entries = config.optJSONArray("networkServers")
        // A window that followed the session onto the server a network chose never knew the one it left.
        val keptBase = serverRules
            ?.takeIf { NetworkWay.of(config).same(formerWay) && !it.base.same(formerWay) }
            ?.takeIf { !config.has("networkBase") && (entries?.length() ?: 0) > 0 }
            ?.let { it.baseServerId to it.baseConfig }
        if (moved) silence.forget()
        judgeSecondLinkAgain()
        val formerManners = manners
        val formerPoint = locationPoint
        val formerServer = sessionServerId
        val formerCircle = circle
        takeSettings(config)
        val rulesGiven = given.rules != before.rules
        val circleGiven = given.circle != before.circle
        if (!rulesGiven) serverRules = rulesOf(config, entries, keptBase)
        if (circleGiven) circle = formerCircle
        val rulesDiffer = rulesGiven || keptBase != null
        lastConfig.offer(
            if (!rulesDiffer && !circleGiven) {
                text
            } else {
                JSONObject(text).apply {
                    if (rulesDiffer) holding(serverRules)
                    if (circleGiven) circling(circle)
                }.toString()
            }
        )
        if (given.hopping != before.hopping) takeHopBand(setOf(formerServer, sessionServerId))
        if (given.dualPath != before.dualPath) keepDualPath() else setDualPathMode(dualPathOf(config))
        publishStatus()
        redrawNotification()
        // The connection the ping keeps open ends on the server the session left.
        if (moved) restartMeters() else if (manners != formerManners) adjustMeters()
        offerState()
        if (locationPoint != formerPoint && locationFed) {
            stopLocation()
            startLocation()
        }
        answer
    }

    private fun startPause(untilWall: Long) {
        if (alwaysOn()) {
            sendError("A pause is not available under always-on", ErrorCode.PAUSE_UNAVAILABLE)
            followSystemGuard()
            return
        }
        val left = untilWall - System.currentTimeMillis()
        if (left <= 0L) return
        if (state.value !in SESSION_UP) return
        val running = Pause(SystemClock.elapsedRealtime() + left)
        forgetReturn()
        overruledOn = trustedHere()
        pause = running
        dropSpare()
        redrawNotification()
        pauseJob = mainScope.launch {
            while (isActive) {
                val remaining = running.deadline - SystemClock.elapsedRealtime()
                if (remaining <= 0L) {
                    resumeFromPause()
                    return@launch
                }
                val toMinute = remaining % MINUTE_MILLIS
                delay(if (toMinute == 0L) minOf(MINUTE_MILLIS, remaining) else toMinute)
                redrawNotification()
            }
        }
        getSystemService<AlarmManager>()?.setAndAllowWhileIdle(
            AlarmManager.ELAPSED_REALTIME_WAKEUP,
            running.deadline,
            pauseAlarm()
        )
        publishStatus()
        SessionHistory.cause(SessionEnd.PAUSED)
        stopForReturn()
    }

    private fun pauseAlarm(): PendingIntent = PendingIntent.getBroadcast(
        this,
        PAUSE_ALARM_REQUEST,
        Intent(TunnelActions.PAUSE_OVER).setPackage(packageName),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
    )

    /** Raises the last accepted config, not one from today's settings. */
    private fun resumeFromPause(byHand: Boolean = false) {
        if (pause == null) return
        endPause()
        if (byHand) overruledOn = networkHere()
        comeBack()
    }

    /** Set where a session stands in a trusted network, which only a hand raises it in. */
    private fun trustedHere(): NetworkFingerprint? = underlayFingerprint()?.takeIf { it in trustedNetworks }

    private fun resumeIfPauseOver() {
        val running = pause ?: return
        if (SystemClock.elapsedRealtime() >= running.deadline) resumeFromPause()
    }

    private fun comeBack() {
        returnOwed = true
        returnTries = 0
        returnRetry?.cancel()
        startReturn()
    }

    private fun startReturn() {
        forgetDeleted()
        if (!returnOwed || heldByRule(null)) return
        if (!start(null)) onReturnRefused()
    }

    /** A record that cannot be opened yet is tried again under the same return. Any other refusal ends it. */
    private fun onReturnRefused() {
        if (lastConfig.unreadable) retryReturn() else forgetReturn()
        checkIdle()
    }

    /** Applies to a session the return raised that came down on its own. Any other reason to be down forgot the return first. */
    private fun retryReturn() {
        if (!returnOwed || pendingStart != null) return
        val wait = RETURN_RETRY_MILLIS.getOrNull(returnTries++)
        if (wait == null) {
            Log.w(TAG, "The tunnel did not come back: every try failed")
            forgetReturn()
            return
        }
        returnRetry?.cancel()
        returnRetry = mainScope.launch {
            delay(wait)
            if (!returnOwed || state.value !in SESSION_DOWN) return@launch
            startReturn()
        }
    }

    private fun forgetReturn() {
        returnOwed = false
        overruledOn = null
        returnRetry?.cancel()
        returnRetry = null
    }

    /** A session down that would come back to a deleted server comes back to nothing: the record goes with its pause and return. */
    private fun forgetServers(serverIds: Set<String>) {
        if (spare?.through in serverIds) dropSpare()
        if (state.value !in SESSION_DOWN || pendingStart != null || switchHold.isHeld || switchAway != null) return
        deletedServers += serverIds
        forgetDeleted()
        if (deletedServers.isEmpty()) return
        forgetRetry?.cancel()
        forgetRetry = mainScope.launch {
            for (wait in RETURN_RETRY_MILLIS) {
                delay(wait)
                forgetDeleted()
                if (deletedServers.isEmpty()) break
            }
            forgetRetry = null
            checkIdle()
        }
    }

    private fun forgetDeleted() {
        if (deletedServers.isEmpty()) return
        val document = lastConfig.open() ?: return
        val leads = document.leadsToAny(deletedServers)
        val deleted = deletedServers
        deletedServers = emptySet()
        if (!leads) {
            if (SpareWay.through(document.accepted.text) in deleted) {
                SpareWay.without(document.accepted.text)?.let { lastConfig.offer(it) }
            }
            return
        }
        Log.i(TAG, "The last config led to a deleted server and is forgotten")
        downByRule = false
        downForPortal = false
        forgetReturn()
        manners = manners.copy(serverName = "", country = "")
        sessionServerId = ""
        family = null
        circle = null
        endPause()
        wantDown()
        lastConfig.forget()
        if (TunnelFamily.ofConfig(document.accepted.text) == TunnelFamily.IKEV2) dependencies.removeIkev2Profile(applicationContext)
        publishStatus()
        checkIdle()
    }

    /** Any path that makes the pause pointless ends it, or its timer would raise a tunnel nobody expects. */
    private fun endPause() {
        if (pause == null) return
        pause = null
        pauseJob?.cancel()
        pauseJob = null
        getSystemService<AlarmManager>()?.cancel(pauseAlarm())
        redrawNotification()
        offerState()
    }

    private fun watchNetwork() {
        if (watching) return
        watching = true
        // A refusal is usually the per-app limit on callbacks, which frees up, and until then the underlay is not heard.
        watchJob = mainScope.launch {
            var attempt = 0
            while (true) {
                try {
                    underlay.bind()
                    return@launch
                } catch (e: CancellationException) {
                    throw e
                } catch (e: RuntimeException) {
                    val wait = registrationRetryDelay(attempt++)
                    Log.e(TAG, "The network under the tunnel cannot be watched, asking again in $wait ms: ${e.javaClass.simpleName}")
                    delay(wait)
                }
            }
        }
        upLinks.listen()
    }

    private fun unwatch() {
        if (!watching) return
        watching = false
        watchJob?.cancel()
        watchJob = null
        underlay.unbind()
        upLinks.stop()
        linkCarries = true
        raiseWatch.linkUp(SystemClock.elapsedRealtime())
        recovery.linkUp()
    }

    private fun underlayFingerprint(): NetworkFingerprint? {
        val snapshot = underlay.snapshot()
        val capabilities = snapshot.capabilities ?: return null
        return fingerprintOf(capabilities, snapshot.linkProperties)
    }

    private fun underlayTransport(): NetworkTransport? = underlay.snapshot().capabilities?.let(::transportOf)

    private fun secondKind(): NetworkTransport = alternativeTransport(underlayTransport(), upLinks.transports)

    private fun secondFree(): Boolean = upLinks.freeOf(secondKind())

    private fun onFirstUnderlay() {
        if (downByRule) {
            if (underlayFingerprint() != null) trustDecides()
            return
        }
        if (trustUndecided) {
            trustUndecided = false
            val here = underlayFingerprint()
            if (here != null && here in trustedNetworks && here != overruledOn) {
                lowerByRule(here)
                if (downByRule) return
            }
        }
        val engine = engine ?: return
        giveUnderlay(engine)
        if (raisedBlind) {
            firstNetworkOwed = true
            if (state.value == CONNECTED) takeFirstNetwork()
        }
        checkInterface()
    }

    /**
     * What a session raised blind took without a network is taken again: the reach past the tunnel, measured
     * before there was anything to reach, and an automatic size taken from no link or another.
     */
    private fun takeFirstNetwork() {
        firstNetworkOwed = false
        raisedBlind = false
        val engine = engine ?: return
        if (engine.isSystemTunnel) return
        if (firstLinkSize() && !proxySession && sizeFollowsLink(engine)) {
            reconnect()
            return
        }
        refreshReach()
    }

    /** The first size a session raised without one learns becomes the one later moves are measured from. */
    private fun firstLinkSize(): Boolean {
        if (linkMtuAtRaise > 0) return false
        val now = underlay.snapshot().linkMtu
        if (now <= 0) return false
        linkMtuAtRaise = now
        val sizedFor = engine?.sizedForLink ?: return false
        return sizedFor != InterfaceMemo.NOT_BY_LINK && sizedFor != InterfaceMemo.BY_HAND && sizedFor != now
    }

    private fun sizeFollowsLink(engine: TunnelEngine): Boolean =
        !downByRule && reconnectOnNetworkChange && engine.channelsInUse <= 1

    private fun onUnderlayChange(changes: Set<NetworkChange>) {
        engine?.let(::giveUnderlay)
        underlayFingerprint()?.let { if (it != overruledOn) overruledOn = null }
        if (NetworkChange.MOVED in changes) {
            forgetSilence()
            onNetworkMoved()
            return
        }
        if (NetworkChange.MTU in changes) onLinkSizeChanged()
        if (NetworkChange.SUBNETS in changes) {
            checkInterface()
            // A new mask is a new fingerprint, which trusted networks and network servers are written against.
            if (!trustDecides()) {
                val engine = engine
                if (engine != null && !engine.isSystemTunnel) scheduleServerJudgement()
            }
        }
        if (NetworkChange.SUBNETS in changes || NetworkChange.RESOLVERS in changes) refreshReach()
    }

    /** Whether the trusted networks settled the session here: lowered on one, or back from one left. */
    private fun trustDecides(): Boolean {
        val here = underlayFingerprint()
        if (here != null && here in trustedNetworks) {
            lowerByRule(here)
            return downByRule || state.value in SESSION_DOWN
        }
        if (!downByRule) return false
        Log.i(TAG, "Left the trusted network: the tunnel comes back")
        downByRule = false
        comeBack()
        return true
    }

    private fun onNetworkMoved() {
        pathRevision++
        linkSizeOwed = false
        decideSecondChannel()
        if (trustDecides()) return
        if (returnOwed && state.value in SESSION_DOWN) {
            Log.i(TAG, "Another network: the return that failed is tried at once")
            comeBack()
            return
        }
        if (state.value in SESSION_DOWN) return
        val engine = engine ?: return
        if (engine.isSystemTunnel) return
        moveOwed = underlay.snapshot().blocked
        if (moveOwed) return
        scheduleServerJudgement()
        if (!reconnectOnNetworkChange || engine.channelsInUse > 1) {
            refreshReach()
            wakeTunnel()
            checkInterface()
            measurePath(again = true)
            return
        }
        if (state.value == RECONNECTING) {
            reconnect()
            return
        }
        if (state.value == CONNECTING) {
            linkSizeOwed = true
        } else if (firstLinkSize() || linkSizeMoved()) {
            reconnect()
            return
        }
        refreshReach()
        checkInterface()
        perform(recovery.moved(SystemClock.elapsedRealtime()))
        measurePath(again = true)
    }

    /** A size fixed by hand owes the link nothing. A measured one is measured again on the new link. */
    private fun linkSizeMoved(): Boolean {
        if (engine?.sizedForLink == InterfaceMemo.BY_HAND) return false
        val now = underlay.snapshot().linkMtu
        return linkMtuAtRaise > 0 && now > 0 && now != linkMtuAtRaise
    }

    private fun onLinkSizeChanged() {
        linkSizeOwed = false
        val engine = engine ?: return
        if (engine.isSystemTunnel || !sizeFollowsLink(engine)) return
        // Raised on a closed network, the engine would give up on a handshake that cannot pass.
        if (state.value == CONNECTING || underlay.snapshot().blocked) {
            linkSizeOwed = true
            return
        }
        if (firstLinkSize() || linkSizeMoved()) reconnect()
    }

    private fun onLinkHealthChange(carrying: Boolean) {
        val now = SystemClock.elapsedRealtime()
        linkCarries = carrying
        if (carrying) {
            raiseWatch.linkUp(now)
            recovery.linkUp()
            payOwedToLink()
            if (getSystemService<PowerManager>()?.isDeviceIdleMode != true) payOwedRaise()
            dualPath.healthy(now)
        } else {
            raiseWatch.linkDown()
            recovery.linkDown()
            dualPath.failing()
        }
        decideSecondChannel()
    }

    /** The move and the size first, as their reconnect rebuilds the interface and measures the path. */
    private fun payOwedToLink() {
        if (underlay.snapshot().blocked) return
        val measure = pathOwed
        pathOwed = false
        if (moveOwed) {
            moveOwed = false
            onNetworkMoved()
            return
        }
        if (linkSizeOwed) onLinkSizeChanged()
        if (interfaceOwed) {
            interfaceOwed = false
            checkInterface()
        }
        if (measure && state.value == CONNECTED) measurePath(again = true)
    }

    private fun lowerByRule(here: NetworkFingerprint) {
        val down = state.value in SESSION_DOWN
        if (downByRule || down && (!returnOwed || here == overruledOn)) return
        if (alwaysOn()) {
            Log.i(TAG, "A trusted network under always-on: the tunnel stays")
            return
        }
        dropSpare()
        Log.i(TAG, "A trusted network (${here.transport}): the tunnel goes down")
        forgetReturn()
        downByRule = true
        downOn = here
        SessionHistory.cause(SessionEnd.RULE)
        redrawNotification()
        publishStatus()
        watchNetwork()
        stopForReturn()
    }

    private fun onReachability(answer: Reachability) {
        when (answer) {
            Reachability.PORTAL -> {
                val engine = engine ?: return
                if (state.value != CONNECTED || engine.isSystemTunnel || alwaysOn()) return
                Log.i(TAG, "The network is a portal: the tunnel goes down to let it sign in")
                forgetReturn()
                overruledOn = trustedHere()
                downForPortal = true
                SessionHistory.cause(SessionEnd.PORTAL)
                publishStatus()
                stopForReturn()
            }
            Reachability.VALIDATED -> {
                if (!downForPortal) return
                Log.i(TAG, "The portal let the device in: the tunnel comes back")
                downForPortal = false
                comeBack()
            }
            else -> Unit
        }
    }

    /** One measurement at a time. Changes during it ask for exactly one more. */
    private fun refreshReach() {
        val engine = engine ?: return
        if (reachBusy) {
            reachAgain = true
            return
        }
        reachBusy = true
        val here = underlayFingerprint()
        workScope.launch {
            try {
                engine.refreshBypassReach()
                engine.underlayNetworkIs(here)
            } catch (e: Exception) {
                Log.w(TAG, "What is reachable past the tunnel was not read: ${e.javaClass.simpleName}")
            }
            withContext(Dispatchers.Main) {
                reachBusy = false
                if (reachAgain) {
                    reachAgain = false
                    refreshReach()
                }
            }
        }
    }

    /**
     * Only `establish` sets routes and app lists, so networks that moved under a live session, or an app of the
     * lists installed during it, take a new interface. An engine that rebuilds none is raised again for an app.
     */
    private fun checkInterface() {
        val engine = engine ?: return
        if (proxySession || engine.isSystemTunnel || state.value != CONNECTED) return
        if (!engine.interfaceOutdated()) return interfaceCaughtUp()
        if (underlay.snapshot().blocked) {
            interfaceOwed = true
            return
        }
        rebuildRetry?.cancel()
        rebuildRetry = null
        val session = generation
        val raising = raises.toList()
        mainScope.launch {
            raising.joinAll()
            var raiseAgain = false
            var rebuilt = false
            // The networks the refused interface was built for: a set that came during the rebuild has its own budget.
            val refusedFor = editLock.withLock {
                if (state.value != CONNECTED || generation != session) return@withLock null
                withContext(Dispatchers.IO) {
                    val target = engine.underlaySubnets
                    try {
                        rebuilt = !engine.interfaceOutdated() || engine.rebuildInterface(newBuilder(), ::protect)
                        raiseAgain = !rebuilt && engine.missingAppArrived()
                        null
                    } catch (e: CancellationException) {
                        throw e
                    } catch (e: Exception) {
                        Log.e(TAG, "The interface was not rebuilt: ${e.javaClass.simpleName}")
                        target
                    }
                }
            }
            when {
                refusedFor != null -> retryRebuild(session, refusedFor)
                raiseAgain && state.value == CONNECTED && generation == session -> {
                    Log.i(TAG, "An app of the lists arrived: the session is raised again for it")
                    reconnect()
                }
                else -> {
                    if (rebuildFailuresOf == session) rebuildFailures = 0
                    if (rebuilt) interfaceCaughtUp()
                }
            }
        }
    }

    private fun interfaceCaughtUp() {
        if (!localNetworksBehind && !appsBehind) return
        localNetworksBehind = false
        appsBehind = false
        publishStatus()
    }

    private fun onPackageAdded(packageName: String?) {
        val engine = engine ?: return
        if (packageName == null) return
        engine.packageAdded(packageName)
        if (!engine.missesApp(packageName)) return
        Log.i(TAG, "An app of the lists was installed: the interface takes it")
        checkInterface()
    }

    private fun retryRebuild(session: Int, target: Set<Subnet>) {
        if (generation != session) return
        if (rebuildFailuresOf != session || rebuildFailuresFor != target) {
            rebuildFailuresOf = session
            rebuildFailuresFor = target
            rebuildFailures = 0
        }
        val wait = REBUILD_RETRY_MILLIS.getOrNull(rebuildFailures++) ?: run {
            if (rebuildFailures == REBUILD_RETRY_MILLIS.size + 1) {
                Log.w(TAG, "The interface stays as it was: every rebuild was refused")
            }
            val networks = engine?.localNetworksMoved() == true
            val apps = engine?.missingAppArrived() == true
            if (networks && !localNetworksBehind || apps && !appsBehind) {
                localNetworksBehind = localNetworksBehind || networks
                appsBehind = appsBehind || apps
                publishStatus()
            }
            // An app missing from an including list goes past the tunnel, so it is retried while the session lasts.
            if (!apps) return
            REBUILD_FOR_APP_MILLIS
        }
        rebuildRetry?.cancel()
        rebuildRetry = mainScope.launch {
            delay(wait)
            if (generation == session) checkInterface()
        }
    }

    private fun reconnect() {
        val engine = engine ?: return
        if (state.value != CONNECTED && state.value != RECONNECTING) return
        val session = generation
        state.set(RECONNECTING)
        val kind = secondKind()
        val channelState = channelUse.state.underBudget(dualPath.budgetSpent)
        val sole = dualPath.mode == DualPathMode.OFF || !sessionRoom
        launchRaise(session) { before ->
            engine.stopMeasuring()
            before.cancelAndWait()
            prepareSizes(engine, kind, channelState, sole)
            giveUnderlay(engine)
            if (proxySession) engine.restartProxy(::protect) else engine.restartTunnel(newBuilder(), ::protect)
        }
    }

    /**
     * Once per path: the size is fixed at `establish`, so taking it is a re-raise a port would pay with every flow.
     * A session kept across a change of network measures [again]: the size it has was measured on the path it left.
     */
    private fun measurePath(again: Boolean = false) {
        val engine = engine ?: return
        if (proxySession || engine.isSystemTunnel) return
        if (engine.pathMeasured && !again) return
        val opened = underlay.snapshot()
        if (opened.blocked) {
            pathOwed = true
            return
        }
        val session = generation
        val path = pathRevision
        val network = opened.network
        fun stands() =
            state.value == CONNECTED && generation == session && pathRevision == path && underlay.snapshot().network == network
        launchRaise(session) { before ->
            before.joinAll()
            // A later move has queued a measurement of its own behind this one.
            if (!withContext(Dispatchers.Main) { stands() }) return@launchRaise
            val size = engine.pathNarrowerThanInterface()
            if (size <= 0) return@launchRaise
            val proceed = withContext(Dispatchers.Main) {
                when {
                    !stands() -> false
                    // A network closed meanwhile let no probe through.
                    underlay.snapshot().closures != opened.closures -> {
                        pathOwed = true
                        payOwedToLink()
                        false
                    }
                    else -> {
                        engine.inputs.pathMtu = size
                        state.set(RECONNECTING)
                        true
                    }
                }
            }
            if (!proceed) return@launchRaise
            stateHeard()
            engine.restartTunnel(newBuilder(), ::protect)
        }
    }

    /** A silence across a sleep or onto another network says nothing of the server, and the app would walk off it. */
    private fun forgetSilence() {
        if (silence.forget()) publishStatus()
    }

    private fun wakeTunnel() {
        if (state.value != CONNECTED) return
        command(session = true) { it.wakeAfterSleep() }
    }

    /**
     * With no entry left the rules still hold the base while the session stands elsewhere: the way back is a
     * choice like any other.
     */
    private fun rulesOf(config: JSONObject, entries: JSONArray?, keptBase: Pair<String, String>?): ServerRules? {
        val savedBase = config.optJSONObject("networkBase")
        if ((entries == null || entries.length() == 0) && keptBase == null && savedBase == null) return null
        val listed = entries ?: JSONArray()
        val choices = (0 until listed.length()).mapNotNull { index ->
            val entry = listed.optJSONObject(index) ?: return@mapNotNull null
            val chosen = entry.optJSONObject("config") ?: return@mapNotNull null
            val transport = fingerprintOfEntry(entry)?.transport ?: return@mapNotNull null
            val network = entry.optJSONObject("network")?.let(::fingerprintOfEntry)
            NetworkServerChoice(transport, network, NetworkWay.of(chosen), chosen.toString(), named = entry.optString("container").isNotEmpty())
        }
        val (baseId, baseConfig) = keptBase ?: savedBase?.let {
            it.optString("sessionServerId") to networkBaseOf(it.optString("config"))
        } ?: (sessionServerId to networkBaseOf(config))
        val base = try {
            NetworkWay.of(JSONObject(baseConfig)).copy(serverId = baseId)
        } catch (e: JSONException) {
            NetworkWay(baseId)
        }
        val servers = NetworkServers(choices, base, baseConfig)
        if (hand) servers.heldByHand(handNetwork)
        return ServerRules(servers, listed, base, baseConfig)
    }

    private fun standingOf(config: JSONObject) =
        NetworkStanding(NetworkWay.of(config), config.optBoolean(NETWORK_MOVED_KEY), PassedWays.of(config))

    private fun sessionWay() = NetworkWay(sessionServerId, sessionReading.container)

    /** A window changing the settings builds this one afresh as `networkBase`, or the return raises the old copy. */
    private fun baseLeft(): NetworkWay? = serverRules?.base?.takeIf { !it.same(sessionWay()) }

    /** Back on a network left meanwhile, the rule is tried again. */
    private fun forgetPassedWays(here: NetworkFingerprint) {
        if ((passedWays ?: return).network == here) return
        passedWays = null
        amendRecord { remove(PassedWays.CONFIG_KEY) }
    }

    /** [config] carrying [rules] on so the session it raises can move again, or none at all. */
    private fun JSONObject.holding(rules: ServerRules?): JSONObject = apply {
        if (rules == null) {
            remove("networkServers")
            remove("networkBase")
        } else {
            put("networkServers", rules.entries)
            put("networkBase", JSONObject().put("sessionServerId", rules.baseServerId).put("config", rules.baseConfig))
        }
    }

    /** [config] carrying [circle] on, so the session it raises can step again, or none at all. */
    private fun JSONObject.circling(circle: ServerCircle?): JSONObject = apply {
        if (circle == null) remove(ServerCircle.CONFIG_KEY) else put(ServerCircle.CONFIG_KEY, circle.entries)
    }

    private fun JSONObject.hopping(band: HopBand): JSONObject = apply {
        if (band.wanted) put(HopBand.CONFIG_KEY, band.toJson()) else remove(HopBand.CONFIG_KEY)
    }

    /** Rewrites the record a process is raised again from. */
    private fun amendRecord(change: JSONObject.() -> Unit) {
        val config = try {
            JSONObject(lastConfig.read())
        } catch (e: JSONException) {
            Log.w(TAG, "The last config does not parse; what the window gave is not written down")
            return
        }
        lastConfig.offer(config.apply(change).toString())
    }

    private fun takeHopBand(servers: Set<String>) {
        val band = hopBand
        command(session = true) { it.setHopBand(band) }
        val base = serverRules?.base
        val otherWay = base?.serverId == sessionServerId && baseLeft() != null
        keep(inBase = base?.serverId in servers && !otherWay) { hopping(band) }
    }

    /** A setting of the device, so the base carries it whichever server that is. */
    private fun keepDualPath() = keep(inBase = true) { put(DualPathMode.CONFIG_KEY, dualPath.mode.wire) }

    /** The next raise reads the learned names from the record. */
    private fun forgetKeptBypass(name: String?) {
        if (state.value in SESSION_UP) {
            keep(inBase = true) { forgetAutoBypass(name) }
        } else if (TunnelFamily.ofConfig(lastConfig.read())?.owner == owner) {
            amendRecord { forgetAutoBypass(name) }
        }
    }

    /** Writes [change] into the record and the base the rules of networks lead back to. */
    private fun keep(inBase: Boolean, change: JSONObject.() -> Unit) {
        if (state.value !in SESSION_UP) return
        val rules = serverRules?.takeIf { inBase }
        if (rules != null) {
            val base = try {
                JSONObject(rules.baseConfig).apply(change).toString()
            } catch (e: JSONException) {
                rules.baseConfig
            }
            serverRules = rulesOf(JSONObject(), rules.entries, rules.baseServerId to base)
        }
        amendRecord {
            change()
            if (rules != null) holding(serverRules)
        }
    }

    /**
     * Whatever the session is doing: a paused one shows its server too, and one down is raised from the record. The
     * record and the file may hold another choice than this service, which never read them or wrote them long ago.
     */
    private fun hideServerName(hidden: Boolean) {
        circle?.entries?.hideServerName(hidden)
        serverRules = serverRules?.let {
            it.entries.hideServerName(hidden)
            rulesOf(JSONObject(), it.entries, it.baseServerId to hidingServerName(it.baseConfig, hidden))
        }
        lastConfig.hideServerName(hidden)
        if (manners.anonymous != hidden) {
            manners = manners.copy(anonymous = hidden)
            redrawNotification()
            // Without a session of its own the document names no server, and would take the last one from the tile.
            if (sessionId != 0L && !handedOver && !destroying) offerState()
        }
        hiddenNameWriter.offer(hidden)
    }

    /** False where no session here took it. */
    private fun replaceServerCircle(text: String?): Boolean {
        if (state.value !in SESSION_UP) return false
        val entries = try {
            JSONArray(text.orEmpty())
        } catch (e: JSONException) {
            Log.w(TAG, "The circle of servers does not parse")
            return false
        }
        given = given.copy(circle = given.circle + 1)
        circle = ServerCircle.of(entries)
        amendRecord { circling(circle) }
        redrawNotification()
        offerState()
        return true
    }

    /**
     * The next server of the circle, raised as a choice by hand: the rules of networks hold until the network
     * changes and then return to it, not to the server left.
     */
    private fun stepCircle() {
        if (!manners.parts.nextServer) return
        circle?.after(sessionServerId)?.let(::stepCircleTo)
    }

    /** The widget names the server, which the notification's button leaves to the circle. */
    private fun stepCircleTo(serverId: String) {
        if (serverId == sessionServerId) return
        circle?.stop(serverId)?.let(::stepCircleTo)
    }

    private fun stepCircleTo(stop: CircleStop) {
        if (state.value != CONNECTED || judging || steppingCircle || switchAway != null || sealingSwitch != null) return
        val circle = circle ?: return
        val target = try {
            circle.raise(stop, serverRules?.entries)
        } catch (e: JSONException) {
            Log.w(TAG, "The next server of the circle does not parse")
            return
        }
        val targetFamily = TunnelFamily.of(target.optString("protocol"))
        if (targetFamily == null) {
            Log.w(TAG, "The next server of the circle names no protocol")
            return
        }
        holdNetworkRulesByHand()
        val text = target.toString()
        Log.i(TAG, "The next server of the circle is raised by hand")
        if (targetFamily.owner != owner) {
            switchToOtherProcess(targetFamily.owner, text, SessionEnd.SWITCHED) { stepCircleTo(stop.serverId) }
            return
        }
        steppingCircle = true
        val session = generation
        val before = given
        mainScope.launch {
            val taken = try {
                applyLive(text, target, session).applied
            } finally {
                steppingCircle = false
            }
            if (taken || state.value != CONNECTED || generation != session) return@launch
            if (given != before) {
                stepCircleTo(stop.serverId)
                return@launch
            }
            SessionHistory.cause(SessionEnd.SWITCHED)
            stopForSwitch()
            start(text)
        }
    }

    private fun holdNetworkRulesByHand() {
        trustUndecided = false
        hand = true
        handNetwork = underlayFingerprint()
        serverRules?.servers?.heldByHand(handNetwork)
        judgeJob?.cancel()
        judgeJob = null
    }

    /** False where no session here took them. */
    private fun replaceNetworkServers(text: String?): Boolean {
        if (state.value !in SESSION_UP) return false
        val entries = try {
            JSONArray(text.orEmpty())
        } catch (e: JSONException) {
            Log.w(TAG, "The servers of networks do not parse")
            return false
        }
        val kept = serverRules?.let { it.baseServerId to it.baseConfig }
        val base = kept ?: sessionAsBase() ?: return false
        given = given.copy(rules = given.rules + 1)
        // A move under way leaves the base: the way back to it is still a choice to make.
        val onBase = kept == null || (baseLeft() == null && !judging)
        serverRules = if (entries.length() == 0 && onBase) {
            null
        } else {
            rulesOf(JSONObject(), entries, base)
        }
        amendRecord { holding(serverRules) }
        judgeServer()
        return true
    }

    /** Null where the session's config does not parse: taken for the base, it would leave no way back. */
    private fun sessionAsBase(): Pair<String, String>? = try {
        sessionServerId to networkBaseOf(JSONObject(lastConfig.read()))
    } catch (e: JSONException) {
        Log.w(TAG, "The last config does not parse; the servers of networks are not taken")
        null
    }

    /** Nothing raised from the record later carries it either. */
    private fun dropSpare() {
        departing = null
        if (spare == null) return
        spare = null
        SpareWay.without(lastConfig.read())?.let { lastConfig.offer(it) }
    }

    private fun networkWorks(): Boolean {
        val under = underlay.snapshot()
        return under.hasNetwork && !under.blocked && linkCarries && reachability.answer != Reachability.PORTAL
    }

    /** False where there is no spare way or it is not its turn. Taken once, whatever comes of it. */
    private fun leaveForSpare(): Boolean {
        val way = spare ?: return false
        val proven = connectedSince > 0L && SystemClock.elapsedRealtime() - connectedSince >= SPARE_PROVEN_MILLIS
        if (!proven || !networkWorks() || judging || steppingCircle || switchAway != null || sealingSwitch != null) return false
        dropSpare()
        Log.i(TAG, "The way in is silent: the session leaves for its spare one")
        departing = way
        departFor(way)
        return true
    }

    private fun departFor(way: SpareWay) {
        val passed = underlayFingerprint()?.let { here ->
            val before = passedWays?.takeIf { it.network == here }?.containers.orEmpty()
            PassedWays(here, before + sessionReading.container)
        }
        fun raised() = way.raise(serverRules?.entries, serverRules?.let { it.baseServerId to it.baseConfig }, circle, passed)
        val target = raised()
        val text = target.toString()
        val targetOwner = way.family?.owner ?: return
        if (targetOwner != owner) {
            switchToOtherProcess(targetOwner, text, SessionEnd.SPARE) { if (departing === way) departFor(way) }
            return
        }
        if (state.value != CONNECTED) {
            raiseSpare(text)
            return
        }
        val session = generation
        mainScope.launch {
            val taken = applyLive(text, target, session).applied
            if (generation != session || state.value !in SESSION_UP) return@launch
            if (taken) startHealth() else if (departing === way) raiseSpare(raised().toString())
        }
    }

    private fun raiseSpare(text: String) {
        spareRaise = SpareRaise(left = lastConfig.read(), raised = text)
        SessionHistory.cause(SessionEnd.SPARE)
        stopForSwitch()
        start(text)
    }

    private fun returnFromSpare(raise: SpareRaise) {
        Log.w(TAG, "The spare way in is silent too: the session goes back to the one it left")
        spareRaise = null
        SessionHistory.cause(SessionEnd.SPARE)
        stopForSwitch()
        start(raise.left)
    }

    /**
     * An engine that waits for a handshake says nothing until it gives up, and the interface goes with it: the
     * session is moved before that, under the hold. Only the time a network carries counts.
     */
    private fun startSpareClock() {
        if (spare == null && spareRaise == null) return
        if (spareJob?.isActive == true) return
        spareJob = mainScope.launch {
            var waited = 0L
            while (isActive) {
                delay(SPARE_LOOK_MILLIS)
                waited = if (networkWorks()) waited + SPARE_LOOK_MILLIS else 0L
                if (waited < SPARE_WAIT_MILLIS) continue
                val raise = spareRaise
                if (raise != null && state.value == CONNECTING) {
                    returnFromSpare(raise)
                    return@launch
                }
                if (state.value == RECONNECTING && leaveForSpare()) return@launch
            }
        }
    }

    private fun stopSpareClock() {
        spareJob?.cancel()
        spareJob = null
    }

    private fun scheduleServerJudgement() {
        judgeJob?.cancel()
        if (serverRules == null) return
        judgeJob = mainScope.launch {
            delay(NETWORK_SERVER_SETTLE_MILLIS)
            judgeServer()
        }
    }

    private fun judgeServer() {
        val rules = serverRules ?: return
        if (state.value !in SESSION_UP) return
        val here = underlayFingerprint()
        if (hand && here != handNetwork) {
            hand = false
            handNetwork = null
        }
        here?.let(::forgetPassedWays)
        val standing = NetworkStanding(sessionWay(), sessionReading.movedByNetwork, passedWays)
        val target = rules.servers.configFor(here, standing) ?: return
        sealingSwitch = null
        val targetConfig = try {
            JSONObject(target)
        } catch (e: JSONException) {
            Log.w(TAG, "The server of this network does not parse")
            return
        }
        // Back on the base with no entry left, nothing is left to return from.
        targetConfig.holding(rules.takeIf { it.entries.length() > 0 }).circling(circle).put(NETWORK_MOVED_KEY, true)
        val targetFamily = TunnelFamily.of(targetConfig.optString("protocol"))
        if (targetFamily == null) {
            Log.w(TAG, "The server of this network names no protocol")
            return
        }
        val text = targetConfig.toString()
        Log.i(TAG, "The network asks for another server")
        if (targetFamily.owner != owner) {
            switchToOtherProcess(targetFamily.owner, text, SessionEnd.MOVED, ::judgeServer)
            return
        }
        if (judging) {
            judgeAgain = true
            return
        }
        if (state.value != CONNECTED) {
            SessionHistory.cause(SessionEnd.MOVED)
            stopForSwitch()
            start(text)
            return
        }
        judging = true
        val session = generation
        val before = given
        mainScope.launch {
            val taken = applyLive(text, targetConfig, session).applied
            judging = false
            // What came meanwhile was judged against the server being left.
            val replaced = given != before
            if (!taken && !replaced && state.value == CONNECTED && generation == session) {
                SessionHistory.cause(SessionEnd.MOVED)
                stopForSwitch()
                start(text)
            }
            if (judgeAgain || replaced) {
                judgeAgain = false
                judgeServer()
            }
        }
    }

    /**
     * Seals [text] off the main thread and then switches, unless a stop, a start or a later switch came meanwhile.
     * One chosen by rules, a circle, a server or a network that changed meanwhile is chosen again through [chooseAgain].
     */
    private fun switchToOtherProcess(target: ServiceOwner, text: String, cause: SessionEnd, chooseAgain: () -> Unit) {
        val asked = SealingSwitch(generation, switchGrounds())
        sealingSwitch = asked
        workScope.launch {
            val handed = HandedStart.of(handoff, text)
            var heard = false
            try {
                withContext(Dispatchers.Main) {
                    val record = recordToLeave(asked)
                    heard = true
                    val standing = stands(asked)
                    if (sealingSwitch === asked) sealingSwitch = null
                    val chosen = standing && switchGrounds() == asked.grounds
                    if (chosen && record != null) {
                        startSwitch(target, text, handed, cause, record)
                        return@withContext
                    }
                    handed?.drop(handoff)
                    if (chosen) {
                        Log.e(TAG, "The record does not open: the session stays, as a failed switch could not come back to it")
                        return@withContext
                    }
                    Log.i(TAG, "A switch overtaken while its config was sealed is dropped")
                    if (standing) chooseAgain()
                }
            } finally {
                if (!heard) handed?.drop(handoff)
            }
        }
    }

    private fun stands(asked: SealingSwitch): Boolean =
        sealingSwitch === asked && generation == asked.session && state.value in SESSION_UP

    /** The record a failed switch comes back to. Null where no try opened it or the switch was overtaken meanwhile. */
    private suspend fun recordToLeave(asked: SealingSwitch): ConfigDocument? {
        for (wait in SWITCH_RECORD_RETRY_MILLIS) {
            if (!stands(asked) || switchGrounds() != asked.grounds) return null
            lastConfig.open()?.let { return it }
            delay(wait)
        }
        return lastConfig.open()
    }

    /** What a switch is chosen by. The rules and the circle are new objects with every change, so identity tells. */
    private fun switchGrounds(): List<Any?> = listOf(serverRules, circle, sessionWay(), hand, underlayFingerprint())

    /** Taken only once the new owner says its session is up: a service that started may still fail to raise it. */
    private fun startSwitch(target: ServiceOwner, text: String, handed: HandedStart?, cause: SessionEnd, record: ConfigDocument) {
        val previous = lastConfig.currentOf(record)
        if (handed == null) {
            switchBack(previous, "The config of the network's server is too long to hand over", ErrorCode.REQUEST_TOO_LARGE)
            return
        }
        SessionHistory.cause(cause)
        forgetReturn()
        val since = connectedSince
        val attempt = SystemClock.elapsedRealtimeNanos()
        lastConfig.offerSwitch(text, attempt, handed.origin, record)
        stopForSwitch()
        val heldBy = if (switchHold.isHeld) owner.className else null
        val started = startOwner(target) {
            putSession(handed, since)
            heldBy?.let { putExtra(TunnelExtras.HELD_BY, it) }
            putExtra(TunnelExtras.SWITCHED_FROM, owner.className)
            putExtra(TunnelExtras.SWITCH_ATTEMPT, attempt)
            putExtra(TunnelExtras.SESSIONS, SessionHistory.handedOn())
            if (cause == SessionEnd.SWITCHED) putExtra(TunnelExtras.BY_HAND, true)
        }
        if (!started) {
            handed.drop(handoff)
            switchBack(previous, "The service of the network's server did not start")
            return
        }
        val deadline = mainScope.launch {
            delay(SWITCH_ANSWER_DEADLINE_MILLIS)
            if (switchAway?.attempt != attempt) return@launch
            Log.w(TAG, "${target.className} did not answer the switch: it keeps the session")
            lastConfig.forgetSwitch()
            forgetSwitchAway()
            releaseHold()
            redrawNotification()
            checkIdle()
        }
        switchAway = SwitchAway(attempt, previous, deadline, watchTarget(target, attempt))
        movedTo = target
        publishStatus()
        redrawNotification()
    }

    /** Bound without creating it, so a target that dies before it answers is noticed before the deadline. */
    private fun watchTarget(target: ServiceOwner, attempt: Long): ServiceConnection? {
        val watch = object : ServiceConnection {
            override fun onServiceConnected(name: ComponentName?, service: IBinder?) = Unit

            override fun onServiceDisconnected(name: ComponentName?) = onTargetDied(attempt)

            override fun onBindingDied(name: ComponentName?) = onTargetDied(attempt)
        }
        val bound = try {
            bindService(Intent(this, target.serviceClass), watch, 0)
        } catch (e: SecurityException) {
            Log.w(TAG, "${target.className} could not be watched: ${e.javaClass.simpleName}")
            false
        }
        if (bound) return watch
        // A refused binding is still released, as the platform asks.
        unwatchTarget(watch)
        return null
    }

    private fun unwatchTarget(watch: ServiceConnection) {
        try {
            unbindService(watch)
        } catch (e: IllegalArgumentException) {
            Log.d(TAG, "The switch target was not bound")
        }
    }

    private fun onTargetDied(attempt: Long) {
        if (switchAway?.attempt != attempt) return
        Log.w(TAG, "The service the session was switched to died before it answered")
        onSwitchAnswered(attempt, failed = true)
    }

    private fun onSwitchAnswered(attempt: Long, failed: Boolean) {
        val away = switchAway
        if (away == null || away.attempt != attempt) {
            Log.d(TAG, "An answer to a switch no longer waited for")
            checkIdle()
            return
        }
        forgetSwitchAway()
        if (failed) {
            switchBack(away.previous, "The network's server did not connect")
        } else {
            lastConfig.forgetSwitch()
            releaseHold()
            // The new owner's notification and state document are the session's now.
            passOn()
            ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_DETACH)
        }
        checkIdle()
    }

    /** The hold stays for the session raised again: its own «connected» or failure releases it. */
    private fun switchBack(previous: KeptConfig, reason: String, code: ErrorCode = ErrorCode.TUNNEL_ERROR) {
        movedTo = null
        sendError(reason, code)
        lastConfig.settle(previous)
        if (!start(previous.text)) releaseHold()
    }

    private fun forgetSwitchAway() {
        val away = switchAway ?: return
        switchAway = null
        away.deadline.cancel()
        away.watch?.let(::unwatchTarget)
    }

    /** Tells the service a rule switched away from whether to raise its session again. */
    private fun answerSwitch(failed: Boolean) {
        val from = switchedFrom ?: return
        switchedFrom = null
        // The answer releases that hold itself, as a release ahead of a refusal opens the window it raises again in.
        if (holdBy == from.className) holdBy = null
        tellSwitchAnswer(from, failed)
    }

    private fun tellSwitchAnswer(from: SwitchedFrom, failed: Boolean) {
        tellService(from.className, TunnelActions.SWITCH_ANSWERED) {
            putExtra(TunnelExtras.SWITCH_ATTEMPT, from.attempt)
            putExtra(TunnelExtras.SWITCH_FAILED, failed)
        }
    }

    private fun startHealth() {
        stopHealth()
        val engine = engine ?: return
        if (engine.isSystemTunnel) return
        stallWatch.forget()
        unheardWatch.forget()
        starvedWatch.forget()
        recovery.sessionUp()
        doubt = false
        healthJob = mainScope.launch {
            while (isActive && state.value == CONNECTED) {
                delay(minOf(stallWatch.lookAgainIn, starvedWatch.lookAgainIn ?: Long.MAX_VALUE))
                healthTick(engine)
            }
        }
    }

    /** [work] off the main thread. A failure other than a cancel is logged as [failed] and answers [fallback]. */
    private suspend fun <T> onEngineThread(failed: String, fallback: T, work: suspend () -> T): T =
        withContext(Dispatchers.IO) {
            try {
                work()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Log.w(TAG, "$failed: ${e.javaClass.simpleName}")
                fallback
            }
        }

    private fun stopHealth() {
        healthJob?.cancel()
        healthJob = null
    }

    private suspend fun healthTick(engine: TunnelEngine) {
        val session = generation
        val peer = channelUse.peer
        val wantedBefore = dualPath.wants(SystemClock.elapsedRealtime(), secondFree())
        val sample = onEngineThread<TunnelStatistics?>("No statistics for the health watch", null) {
            engine.statistics()
        } ?: return
        if (session != generation || state.value != CONNECTED) return
        SessionHistory.counted(sample.rxBytes, sample.txBytes)

        if (dualPath.countSecondLink(sample.meteredSecondChannelBytes)) {
            Log.i(TAG, "The metered budget of the second channel is spent")
            decideSecondChannel()
        }
        // A count that fell is an engine counting from zero again: the ceiling moves with it.
        tellMeteredCeiling()
        channelUse.engineSaid(sample.secondChannel, sample.secondChannelLink, peer)?.let { channel ->
            Log.i(TAG, "The second channel has no path to the server")
            command(session = true) { it.setSecondChannel(channel, false) }
            tellChannelState()
        }
        announceNetworks()

        val wasUnanswered = silence.unanswered
        val wasStarving = starvedWatch.starving
        val withoutHandshake = !engine.hasHandshake
        val handshake = if (withoutHandshake) SESSION_UP_WITHOUT_HANDSHAKE else sample.lastHandshakeSeconds
        var now = SystemClock.elapsedRealtime()
        var stalled = stallWatch.stalled(now, sample.ownRxBytes, sample.ownTxBytes, handshake)
        var unheard = unheardWatch.unheard(
            now,
            sample.ownRxBytes,
            sample.deliveredBytes,
            handshake,
            sample.answerWindowSeconds * 1000L
        )
        var starving = withoutHandshake && starvedWatch.starved(now, sample.ownRxBytes, sample.ownTxBytes)
        if (withoutHandshake && (stalled || unheard || starving) && !doubt) {
            val reached = onEngineThread<Boolean?>("The probe through the session failed", null) {
                engine.reachedWithin(REACH_TIMEOUT_MS.toLong())
            } == true
            if (session != generation || state.value != CONNECTED) return
            if (reached) {
                stallWatch.forget()
                unheardWatch.forget()
                starvedWatch.forget()
                stalled = false
                unheard = false
                starving = false
            } else {
                doubt = true
            }
            now = SystemClock.elapsedRealtime()
        }
        if (!stalled && !unheard && !starving) doubt = false

        silence.sample(sample.ownRxBytes)
        if ((stalled || unheard) && silence.heardNothing()) Log.w(TAG, "The server says nothing since the reconnect")
        if (starving && silence.starvedAgain()) Log.w(TAG, "The server still answers in scraps since the reconnect")
        if (starvedWatch.served) silence.served()
        // Without a network the silence is not the way's, and the spare one waits with it.
        if (!wasUnanswered && silence.unanswered && spare != null) {
            if (!networkWorks()) {
                silence.forget()
            } else if (leaveForSpare()) {
                silence.forget()
                return
            }
        }
        if (wasUnanswered != silence.unanswered || wasStarving != starvedWatch.starving) publishStatus()

        val step = when {
            stalled -> {
                dualPath.stalled(now)
                recovery.stalled(now)
            }
            unheard || starving -> recovery.stalled(now)
            else -> {
                dualPath.carrying()
                recovery.unanswered(now, sample.ownRxBytes, handshake)
            }
        }
        perform(step)
        if (step == RecoveryStep.RAISE) doubt = false
        if (dualPath.wants(SystemClock.elapsedRealtime(), secondFree()) != wantedBefore) decideSecondChannel()
    }

    private fun perform(step: RecoveryStep) {
        when (step) {
            RecoveryStep.NONE -> Unit
            RecoveryStep.WAKE -> wakeTunnel()
            RecoveryStep.RAISE -> {
                if (state.value != CONNECTED) return
                Log.i(TAG, "The session goes on a new socket")
                command(session = true) { it.rebindSocket() }
            }
            RecoveryStep.RECONNECT -> {
                Log.i(TAG, "The session reconnects")
                silence.reconnected()
                reconnect()
            }
        }
    }

    private fun startRaiseClock() {
        if (raiseClockJob?.isActive == true) return
        raiseWatch.started(SystemClock.elapsedRealtime())
        raiseClockJob = mainScope.launch {
            while (isActive) {
                delay(RAISE_CLOCK_MILLIS)
                when (raiseWatch.overdue(SystemClock.elapsedRealtime(), underlay.snapshot().hasNetwork)) {
                    RaiseStep.NONE -> Unit
                    RaiseStep.CHECK_LINK -> {
                        Log.w(TAG, "The session is slow to come up: asking the system to check the network")
                        underlay.requestRecheck()
                    }
                    RaiseStep.AGAIN -> {
                        Log.w(TAG, "The session did not come up in time: raising it from scratch")
                        raiseClockJob = null
                        stopForSwitch()
                        start(null)
                        return@launch
                    }
                    RaiseStep.GIVE_UP -> {
                        Log.e(TAG, "The session did not come up in time again")
                        raiseClockJob = null
                        sendError("The session did not come up in time", ErrorCode.TUNNEL_ERROR)
                        stopPlainly()
                        return@launch
                    }
                }
            }
        }
    }

    private fun stopRaiseClock(carrying: Boolean) {
        raiseClockJob?.cancel()
        raiseClockJob = null
        if (carrying) raiseWatch.carrying() else raiseWatch.stopped()
    }

    private fun setDualPathMode(mode: DualPathMode) {
        if (mode == dualPath.mode) return
        dualPath.setMode(mode)
        decideSecondChannel()
        tellMeteredCeiling()
    }

    /** The engine stopped at the ceiling between two counts. A late word of a session gone changes nothing. */
    private fun onMeteredBudgetSpent() {
        if (state.value != CONNECTED || !dualPath.spentByEngine()) return
        Log.i(TAG, "The engine stopped the second channel at its metered budget")
        decideSecondChannel()
        tellMeteredCeiling()
    }

    private fun tellMeteredCeiling() {
        val ceiling = dualPath.meteredCeiling()
        if (ceiling == toldCeiling) return
        toldCeiling = ceiling
        command(session = true) { it.setMeteredCeiling(ceiling) }
    }

    private fun decideSecondChannel() {
        cancelChannelTimer()
        val engine = engine
        val now = SystemClock.elapsedRealtime()
        if (state.value != CONNECTED || engine == null || engine.isSystemTunnel || !dualPath.wants(now, secondFree())) {
            releaseSecondChannel(noRoom = false)
            return
        }
        if (!sessionRoom) {
            releaseSecondChannel(noRoom = true)
            return
        }
        val kind = secondKind()
        val heldKind = secondChannel.heldTransport
        if (heldKind != null && heldKind != kind) {
            channelUse.moved()?.let { channel -> command(session = true) { it.setSecondChannel(channel, false) } }
        }
        if (!secondChannel.hold(kind)) {
            holdClock.released()
            channelUse.dropped()
        }
        tellChannelState()
        announceNetworks()
        val again = dualPath.decidesAgainAt(now, secondFree())
        if (again > now) {
            val timer = Runnable {
                channelTimer = null
                decideSecondChannel()
            }
            channelTimer = timer
            mainHandler.postDelayed(timer, again - now)
        }
    }

    private fun releaseSecondChannel(noRoom: Boolean) {
        cancelChannelTimer()
        secondChannel.release()
        holdClock.released()
        if (noRoom) channelUse.noRoom() else channelUse.dropped()
        tellChannelState()
        command(session = false) { it.setSecondChannel(0L, false) }
        announceNetworks()
    }

    private fun cancelChannelTimer() {
        channelTimer?.let(mainHandler::removeCallbacks)
        channelTimer = null
    }

    private fun tellChannelState() {
        val said = channelUse.state.underBudget(dualPath.budgetSpent)
        command(session = false) { it.inputs.secondChannel = said }
    }

    private fun onChannelHeld(kind: NetworkTransport) {
        Log.i(TAG, "A second channel on $kind is asked for")
        holdClock.held()
        channelUse.held()
        tellChannelState()
    }

    private fun onChannelAvailable(channel: Long) {
        val metered = secondChannel.metered(channel)
        val size = secondChannel.linkMtu(channel)
        secondChannel.heldTransport?.let { linkSizes.remember(it, size) }
        val fits = fitsSession(size, sessionMtu)
        if (!fits) Log.w(TAG, "The second link is narrower than the session")
        channelUse.available(channel, fits, secondChannel.families(channel))?.let { given ->
            command(session = true) { it.setSecondChannel(given, given != 0L && metered) }
        }
        if (fits && channelUse.channel != channel) Log.w(TAG, "The second link has no path to the server's family")
        tellChannelState()
    }

    /** A link let go for the old server's family may reach the new one. The engine says so again if not. */
    private fun judgeSecondLinkAgain() {
        channelUse.peerChanged()
        val link = secondChannel.usable()
        if (link != null && channelUse.channel == 0L) onChannelAvailable(link) else tellChannelState()
    }

    private fun onChannelLost(channel: Long, blocked: Boolean) {
        channelUse.lost(channel, blocked)?.let { given -> command(session = true) { it.setSecondChannel(given, false) } }
        tellChannelState()
        announceNetworks()
    }

    private fun announceNetworks() {
        val carried = channelUse.carried
        val networks = if (carried != 0L) {
            listOfNotNull(underlay.snapshot().network, secondChannel.network(carried)).toTypedArray()
        } else {
            null
        }
        val previous = namedNetworks
        val same = if (networks == null || previous == null) networks == null && previous == null else networks.contentEquals(previous)
        if (networksNamed && same) return
        namedNetworks = networks
        // Named only once taken: without an interface the system refuses, and the next call must try again.
        val taken = try {
            setUnderlyingNetworks(networks)
        } catch (e: RuntimeException) {
            Log.w(TAG, "The networks of the session were not named: ${e.javaClass.simpleName}")
            false
        }
        networksNamed = taken
        if (!taken && state.value == CONNECTED && holdable()) Log.w(TAG, "The system did not take the networks of the session")
    }

    /** Commands reach the engine in order on one thread. One meant for a session is dropped after it. */
    private fun command(session: Boolean, block: (TunnelEngine) -> Unit) {
        val engine = engine ?: return
        val issued = generation
        commandScope.launch {
            if (session && issued != generation) return@launch
            try {
                block(engine)
            } catch (e: Exception) {
                Log.w(TAG, "An engine command failed: ${e.javaClass.simpleName}")
            }
        }
    }

    private fun updateStatistics() {
        val wanted = statisticsFor.isNotEmpty() && bound && state.value == CONNECTED
        if (!wanted) {
            statisticsJob?.cancel()
            statisticsJob = null
            return
        }
        if (statisticsJob?.isActive == true) return
        statisticsJob = mainScope.launch {
            while (isActive) {
                val engine = engine
                val sample = onEngineThread("No statistics", TunnelStatistics.EMPTY) {
                    engine?.statistics()?.copy(sampledAtMillis = SystemClock.elapsedRealtime()) ?: TunnelStatistics.EMPTY
                }
                clients.sendAll(ServiceEvent.STATISTICS) { sample.copy(secondChannelHeldMillis = holdClock.millis()).toBundle() }
                if (proxyClients() != toldProxyClients) publishStatus()
                delay(STATISTICS_MILLIS)
            }
        }
    }

    private fun interactive(): Boolean = getSystemService<PowerManager>()?.isInteractive ?: true

    /** Whether the lock screen keeps the notification from being read. */
    private fun lockedAway(): Boolean =
        manners.hiddenOnLockScreen && getSystemService<KeyguardManager>()?.isDeviceLocked == true

    /** The speed and the ping of the notification, which only a lit screen that shows it reads. */
    private fun restartMeters() {
        stopMeters()
        adjustMeters()
    }

    /** A meter already running as it should is left to run: started over, the ping asks the far end again. */
    private fun adjustMeters() {
        val parts = manners.parts
        val shown = state.value == CONNECTED && engine?.isSystemTunnel == false && notification.enabled(manners.quiet) &&
            interactive() && !lockedAway()
        if (!shown || !parts.speed) stopSpeed() else if (speedJob == null) startSpeed()
        // A session without a server has no far end to time.
        val wanted = PingPlan(pingRoute, parts.pingSeconds * 1_000L).takeIf { shown && parts.ping && family != TunnelFamily.LOCAL }
        if (wanted == pingPlan) return
        stopPing()
        wanted?.let(::startPing)
    }

    private fun startSpeed() {
        speedMeter.reset()
        speedJob = mainScope.launch {
            while (isActive) {
                delay(SPEED_MILLIS)
                val speed = speedMeter.sample() ?: continue
                if (state.value != CONNECTED) continue
                val line = speedLine(speed)
                if (line == lastSpeedLine) continue
                lastSpeedLine = line
                redrawNotification(metersOnly = true)
            }
        }
    }

    private fun startPing(plan: PingPlan) {
        pingPlan = plan
        val ping = dependencies.pinger(plan.route)
        pinger = ping
        pingJob = mainScope.launch {
            while (isActive) {
                val millis = withContext(Dispatchers.IO) { ping.sample() }
                if (state.value == CONNECTED) {
                    val line = pingLine(this@TunnelService, millis)
                    if (line != lastPingLine) {
                        lastPingLine = line
                        redrawNotification(metersOnly = true)
                    }
                }
                delay(plan.everyMillis)
            }
        }
    }

    private fun stopMeters() {
        stopSpeed()
        stopPing()
    }

    private fun stopSpeed() {
        speedJob?.cancel()
        speedJob = null
        lastSpeedLine = null
    }

    /** Closed here rather than as the job ends: a cancelled job first waits out the request it blocks in. */
    private fun stopPing() {
        pingJob?.cancel()
        pingJob = null
        pinger?.close()
        pinger = null
        pingPlan = null
        lastPingLine = null
    }

    private fun onNotificationsAllowed() {
        redrawNotification()
        restartMeters()
    }

    private fun notificationView(): NotificationView = NotificationView(
        state = state.value,
        pauseLeftMillis = pause?.leftMillis(),
        downByRule = downByRule,
        switching = switchAway != null,
        reconnectable = engine?.isSystemTunnel != true,
        nextServer = circle?.after(sessionServerId) != null,
        serverName = manners.serverName,
        familyLabel = family?.label.orEmpty(),
        quiet = manners.quiet,
        anonymous = manners.anonymous,
        hiddenOnLockScreen = manners.hiddenOnLockScreen,
        countsBytes = countsBytes,
        speedLine = lastSpeedLine,
        parts = manners.parts,
        pingLine = lastPingLine,
        connectedAtWall = connectedAtWall.takeIf { it > 0L }
    )

    /** Not without the permission or after the session went to another process, and never for an unchanged text. */
    private fun redrawNotification(metersOnly: Boolean = false) {
        if (handedOver || destroying) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && !notification.enabled(manners.quiet)) return
        val view = notificationView()
        val words = localized()
        val texts = notificationTexts(words, view)
        notification.post(notification.build(view, words, texts, metersOnly))
        postedTexts = texts
    }

    @VisibleForTesting
    internal val sessionState: TunnelState get() = state.value

    @VisibleForTesting
    internal val postedNotificationTexts: NotificationTexts? get() = postedTexts

    private fun startLocation() {
        val point = locationPoint ?: return
        locationFed = true
        try {
            dependencies.startLocation(applicationContext, point)
        } catch (e: RuntimeException) {
            Log.e(TAG, "The location was not fed: ${e.javaClass.simpleName}")
        }
    }

    private fun stopLocation() {
        if (!locationFed) return
        locationFed = false
        try {
            dependencies.stopLocation(applicationContext)
        } catch (e: RuntimeException) {
            Log.e(TAG, "The location feed did not stop: ${e.javaClass.simpleName}")
        }
    }

    private fun registerReceivers() {
        registerInternalReceiver(
            receiver,
            TunnelActions.CONNECT,
            TunnelActions.DISCONNECT,
            TunnelActions.RECONNECT,
            TunnelActions.NEXT_SERVER,
            TunnelActions.PAUSE_OVER,
            TunnelActions.PAUSE,
            TunnelActions.RESUME,
            TunnelActions.CANCEL_WAIT,
            TunnelActions.STEP_TO,
            TunnelActions.REDRAW_NOTIFICATION,
            TunnelActions.LET_THROUGH
        )
        val system = buildList {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                add(NotificationManager.ACTION_NOTIFICATION_CHANNEL_BLOCK_STATE_CHANGED)
                add(NotificationManager.ACTION_APP_BLOCK_STATE_CHANGED)
            }
            add(Intent.ACTION_SCREEN_ON)
            add(Intent.ACTION_SCREEN_OFF)
            add(Intent.ACTION_USER_PRESENT)
            add(PowerManager.ACTION_DEVICE_IDLE_MODE_CHANGED)
        }
        registerInternalReceiver(systemReceiver, *system.toTypedArray())
        val packages = IntentFilter(Intent.ACTION_PACKAGE_ADDED).apply { addDataScheme("package") }
        ContextCompat.registerReceiver(this, packageReceiver, packages, ContextCompat.RECEIVER_NOT_EXPORTED)
        receiversRegistered = true
    }

    private val packageReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            onPackageAdded(intent.data?.schemeSpecificPart)
        }
    }

    private val systemReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            onBroadcast(intent)
        }
    }

    private fun unregisterReceivers() {
        if (!receiversRegistered) return
        receiversRegistered = false
        unregisterInternalReceiver(receiver)
        unregisterInternalReceiver(systemReceiver)
        unregisterInternalReceiver(packageReceiver)
        wakeJob?.cancel()
    }

    private fun onBroadcast(intent: Intent) {
        when (intent.action) {
            // The switch's answer decides: a start here would release the hold the new owner raises under.
            TunnelActions.CONNECT -> if (switchAway == null) start(null)
            TunnelActions.DISCONNECT -> if (intent.getStringExtra(TunnelExtras.OWNER).let { it == null || it == owner.className } && !stopIsStale(intent)) {
                holdNetworkRulesByHand()
                stopByHuman(intent.getBooleanExtra(TunnelExtras.SWITCHING, false))
            }
            TunnelActions.RECONNECT -> if (engine?.isSystemTunnel == false) {
                Log.i(TAG, "The session is raised again by hand")
                reconnect()
            }
            TunnelActions.NEXT_SERVER -> if (engine?.isSystemTunnel == false) stepCircle()
            TunnelActions.PAUSE_OVER -> resumeIfPauseOver()
            TunnelActions.PAUSE -> startPause(intent.getLongExtra(TunnelExtras.PAUSED_UNTIL, 0L))
            TunnelActions.RESUME -> resumeFromPause(byHand = true)
            TunnelActions.CANCEL_WAIT -> if (state.value == WAITING) {
                holdNetworkRulesByHand()
                stopByHuman(switching = false)
            }
            TunnelActions.STEP_TO -> if (engine?.isSystemTunnel == false) {
                intent.getStringExtra(TunnelExtras.SERVER_ID)?.let(::stepCircleTo)
            }
            TunnelActions.REDRAW_NOTIFICATION -> redrawNotification()
            TunnelActions.LET_THROUGH -> if (intent.getStringExtra(TunnelExtras.OWNER) == owner.className) {
                intent.getStringExtra(TunnelExtras.APP)?.let(::letAppThrough)
            }
            NotificationManager.ACTION_NOTIFICATION_CHANNEL_BLOCK_STATE_CHANGED,
            NotificationManager.ACTION_APP_BLOCK_STATE_CHANGED ->
                if (notification.enabled(manners.quiet)) onNotificationsAllowed() else stopMeters()
            Intent.ACTION_SCREEN_ON -> onScreenOn()
            Intent.ACTION_SCREEN_OFF -> stopMeters()
            Intent.ACTION_USER_PRESENT -> adjustMeters()
            PowerManager.ACTION_DEVICE_IDLE_MODE_CHANGED -> onIdleModeChanged()
        }
    }

    private fun onScreenOn() {
        resumeIfPauseOver()
        if (sleeping) {
            sleeping = false
            recovery.woke()
            forgetSilence()
            payOwedRaise()
            wakeJob?.cancel()
            val session = generation
            wakeJob = mainScope.launch {
                delay(WAKE_STEP_DELAY_MILLIS)
                if (generation != session) return@launch
                val engine = engine ?: return@launch
                if (state.value == CONNECTED && !engine.isSystemTunnel) {
                    perform(recovery.stalled(SystemClock.elapsedRealtime()))
                }
            }
        }
        wakeTunnel()
        restartMeters()
    }

    private fun onIdleModeChanged() {
        val idle = getSystemService<PowerManager>()?.isDeviceIdleMode == true
        if (!idle) {
            payOwedRaise()
            return
        }
        if (sleeping) return
        sleeping = true
        wakeJob?.cancel()
        recovery.sleeping()
    }

    private fun payOwedRaise() {
        val engine = engine ?: return
        if (state.value == CONNECTED && !engine.isSystemTunnel) perform(recovery.owed(SystemClock.elapsedRealtime()))
    }

    private fun stopLoops() {
        stopHealth()
        stopMeters()
        statisticsJob?.cancel()
        pauseJob?.cancel()
        raiseClockJob?.cancel()
        stopSpareClock()
        cancelChannelTimer()
    }

    companion object {
        /** Opened by name: a service does not depend on the screens. */
        const val CONSENT_ACTIVITY = "io.verqis.client.VpnConsentActivity"

        private val births = AtomicInteger()
    }
}

/** A switch by a network's rule waiting for the new owner to say whether its session came up. */
private class SwitchAway(val attempt: Long, val previous: KeptConfig, val deadline: Job, val watch: ServiceConnection?)

/** A session raised on its spare way, [left] being the config to come back to where that does not come up. */
private class SpareRaise(val left: String, val raised: String)

private class SealingSwitch(val session: Int, val grounds: List<Any?>)

private class SwitchedFrom(val className: String, val attempt: Long)

/** Who handed a start over: told by the session the start raises, never by one still stopping when it came. */
private class StartSender(val handOverFrom: String?, val handOverSession: Long, val holdBy: String?, val switchedFrom: SwitchedFrom?) {
    companion object {
        fun of(intent: Intent): StartSender? {
            val handOverFrom = intent.getStringExtra(TunnelExtras.HAND_OVER_FROM)
            val holdBy = intent.getStringExtra(TunnelExtras.HELD_BY)
            val switchedFrom = intent.getStringExtra(TunnelExtras.SWITCHED_FROM)?.let {
                SwitchedFrom(it, intent.getLongExtra(TunnelExtras.SWITCH_ATTEMPT, 0L))
            }
            if (handOverFrom == null && holdBy == null && switchedFrom == null) return null
            return StartSender(handOverFrom, intent.getLongExtra(TunnelExtras.HAND_OVER_SESSION, 0L), holdBy, switchedFrom)
        }
    }
}

/** A null [text] is read from the record when the start runs: it could not be opened when it was asked for. */
private class PendingStart(val text: String?, val sender: StartSender?, val origin: String?)

/**
 * The record a new process is raised from: written in the background as a last word, read from what was
 * offered until the record caught up.
 */
private class LastConfig(private val record: ConfigRecord, scope: CoroutineScope) {
    private class Offer(val document: ConfigDocument, val revision: RecordRevision)

    private val offered = AtomicReference<Offer?>(null)

    /** Kept after the record caught up: a start compares against it, not against the disk. */
    @Volatile
    private var lastOffered: String? = null

    @Volatile
    private var lastDocument: ConfigDocument? = null

    /** The attempt of the unconfirmed switch this process's session stands on, 0 for none. */
    @Volatile
    private var ownSwitch = 0L

    private val writer = LatestWriter<Offer>(scope) { offer ->
        val written = try {
            record.write(offer.document, offer.revision)
        } catch (e: Exception) {
            Log.e(TAG, "The last config could not be written: ${e.javaClass.simpleName}")
            false
        }
        // A write refused for a later one also ends here: what is read from then on is that later config.
        if (written) offered.compareAndSet(offer, null)
        written
    }

    fun offered(): String? = lastOffered

    /** The last read found a record it could not open, which is not a record that is not there. */
    @Volatile
    var unreadable = false
        private set

    /** A record that does not open is answered by the last document offered here. */
    fun document(): ConfigDocument = open() ?: lastDocument ?: ConfigDocument.NONE

    /** Null for a record that does not open. */
    fun open(): ConfigDocument? {
        val read = offered.get()?.document ?: try {
            record.read()
        } catch (e: Exception) {
            Log.e(TAG, "The last config could not be read: ${e.javaClass.simpleName}")
            null
        }
        unreadable = read == null
        return read
    }

    /** What this process's session stands on. A switch another process left unconfirmed is not it. */
    fun current(): KeptConfig = currentOf(document())

    fun currentOf(document: ConfigDocument): KeptConfig =
        document.switching?.takeIf { it.attempt == ownSwitch }?.config ?: document.accepted

    fun read(): String = open()?.let(::currentOf)?.text ?: lastOffered.orEmpty()

    /** Inside this process's unconfirmed switch the switch changes, otherwise the accepted config does. */
    fun offer(text: String, origin: String? = null) {
        val document = document()
        val own = document.switching?.takeIf { it.attempt == ownSwitch }
        val next = if (own == null) {
            ConfigDocument(KeptConfig(text, origin ?: document.accepted.origin))
        } else {
            document.copy(switching = KeptSwitch(KeptConfig(text, origin ?: own.config.origin), own.attempt))
        }
        put(next, text)
    }

    /** Over no [record] nothing is written: the switch would take the accepted config's place, and its sender wrote both. */
    fun offerSwitch(text: String, attempt: Long, origin: String, record: ConfigDocument?) {
        ownSwitch = attempt
        if (record == null) {
            lastOffered = text
            lastDocument = null
        } else {
            put(record.copy(switching = KeptSwitch(KeptConfig(text, origin), attempt)), text)
        }
    }

    /** The switch this process's session came up on is the accepted config from now on. With the record shut it stays a switch. */
    fun confirmSwitch() {
        if (ownSwitch == 0L) return
        val document = open() ?: return
        val own = document.switching?.takeIf { it.attempt == ownSwitch }
        ownSwitch = 0L
        own?.let { put(ConfigDocument(it.config), it.config.text) }
    }

    /** The session went back to [kept]: the switch away from it is over. */
    fun settle(kept: KeptConfig) {
        ownSwitch = 0L
        put(ConfigDocument(kept), kept.text)
    }

    /** The switch went to its new owner, which confirms it from now on. */
    fun forgetSwitch() {
        ownSwitch = 0L
    }

    /** A switch another process left unconfirmed takes the choice too, and stays a switch. */
    fun hideServerName(hidden: Boolean) {
        val document = open() ?: return
        val next = document.hidingServerName(hidden)
        if (next != document) put(next, currentOf(next).text)
    }

    /** Nothing is raised from it any more, in this process or a new one. */
    fun forget() {
        ownSwitch = 0L
        put(ConfigDocument.NONE, "")
    }

    /**
     * A switch left unconfirmed by a process that is gone is taken only where [applies] still holds for it, and
     * stays a switch until a session of [ours] confirms it. Null while the record cannot be opened.
     */
    fun restore(applies: (accepted: String, switching: String) -> Boolean, ours: (String) -> Boolean): String? {
        val document = open() ?: return null
        val switching = document.switching
        if (switching == null || switching.attempt == ownSwitch) return currentOf(document).text
        if (!applies(document.accepted.text, switching.config.text)) {
            put(ConfigDocument(document.accepted), document.accepted.text)
            return document.accepted.text
        }
        if (ours(switching.config.text)) ownSwitch = switching.attempt
        return switching.config.text
    }

    private fun put(document: ConfigDocument, text: String) {
        val offer = Offer(document, record.revision())
        lastOffered = text
        lastDocument = document
        offered.set(offer)
        writer.offer(offer)
    }

    suspend fun settled() = writer.settled()
}
