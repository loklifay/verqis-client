package io.verqis.client.flutter

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.content.pm.PackageManager
import android.net.VpnService
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.SystemClock
import androidx.annotation.VisibleForTesting
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.PluginRegistry
import io.verqis.client.awg.lookupServerEncrypted
import io.verqis.client.flutter.pigeon.FlutterError
import io.verqis.client.flutter.pigeon.NeighbourAddressCall
import io.verqis.client.flutter.pigeon.PlatformLogsMessage
import io.verqis.client.flutter.pigeon.PortHoppingCall
import io.verqis.client.flutter.pigeon.ProxyGuestCall
import io.verqis.client.flutter.pigeon.ReconfigureAnswer
import io.verqis.client.flutter.pigeon.TrafficCoverCall
import io.verqis.client.flutter.pigeon.TunnelHostApi
import io.verqis.client.ikev2.releaseIkev2Profile
import io.verqis.client.ikev2.systemIkev2Held
import io.verqis.client.protocol.ErrorCode
import io.verqis.client.protocol.HopBand
import io.verqis.client.protocol.LiveWait
import io.verqis.client.protocol.TrafficCover
import io.verqis.client.protocol.TunnelState
import io.verqis.client.protocol.TunnelStatistics
import io.verqis.client.protocol.proxyProfileOf
import io.verqis.client.service.ChannelKeys
import io.verqis.client.service.ConfigDocument
import io.verqis.client.service.ConfigRecord
import io.verqis.client.service.HandedConfig
import io.verqis.client.service.HandedStart
import io.verqis.client.service.MessengerSender
import io.verqis.client.service.SealedConfigRecord
import io.verqis.client.service.ServiceAction
import io.verqis.client.service.ServiceEvent
import io.verqis.client.service.ServiceOwner
import io.verqis.client.service.ServiceQuestion
import io.verqis.client.service.SessionHistory
import io.verqis.client.service.TunnelExtras
import io.verqis.client.service.TunnelFamily
import io.verqis.client.service.TunnelStateDocument
import io.verqis.client.service.TunnelStateFile
import io.verqis.client.service.XrayProbeRequest
import io.verqis.client.service.isTunnelProcessAlive
import io.verqis.client.service.putSession
import io.verqis.client.service.startTunnelService
import io.verqis.client.service.stopTunnelService
import io.verqis.client.service.supportsLiveUpdates
import io.verqis.client.Diagnostics
import io.verqis.client.sessionAlive
import io.verqis.client.settledStateOf
import io.verqis.client.util.ConfigHandoff
import io.verqis.client.util.Log
import io.verqis.client.util.Prefs
import io.verqis.client.util.Reachability
import io.verqis.client.util.UnderlyingReachability
import io.verqis.client.util.Unexpected
import io.verqis.client.util.activeReachability
import io.verqis.client.xray.EngineProcess
import kotlin.coroutines.CoroutineContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONException
import org.json.JSONObject

private const val TAG = "TunnelPlugin"

internal const val STATE_CHANNEL = "io.verqis.client/tunnel/state"
internal const val STATISTICS_CHANNEL = "io.verqis.client/tunnel/stats"

/** The window's request codes, the plugins of pub in the same window must not use them. */
internal const val CONSENT_REQUEST = 1
internal const val NOTIFICATION_REQUEST = 2

internal const val ROUTE_DEADLINE_MILLIS = 5_000L

/** Past the engine's own wait for the resolver. */
internal const val RESOLVER_DEADLINE_MILLIS = 8_000L

/** Past both questions of the engine's check. */
internal const val RESOLVER_CHECK_DEADLINE_MILLIS = 12_000L

/** Read from memory: later means no service. */
internal const val NAMES_DEADLINE_MILLIS = 2_000L

/** Read from memory too. */
internal const val SESSIONS_DEADLINE_MILLIS = 2_000L

/** Both sides wait for their resolver at once. */
internal const val COMPARE_DEADLINE_MILLIS = 8_000L

/** A new interface, an engine on it and a slow handshake. */
internal const val RECONFIGURE_DEADLINE_MILLIS = 20_000L

/** Taken on the service's main thread: later means no session owner answers. */
internal const val NETWORK_SERVERS_DEADLINE_MILLIS = 5_000L
internal const val PROXY_GUEST_DEADLINE_MILLIS = 5_000L

internal const val SESSION_PROBE_MARGIN_MILLIS = 8_000L
internal const val HAND_OVER_DEADLINE_MILLIS = 45_000L

/** A launched service not attached by then never will be: a process to create and a messenger to hand over. */
internal const val ATTACH_DEADLINE_MILLIS = 15_000L

/** A service that never took the registration answers the window's requests but broadcasts nothing to it. */
internal const val REGISTER_RETRY_MILLIS = 1_000L
internal const val REGISTER_ATTEMPTS = 5

internal const val STATISTICS_RETRY_MILLIS = 1_000L

/** The service's own wait for its engine to stop and its last write, and a margin. */
internal const val FORGET_WAIT_MILLIS = 12_000L
internal const val FORGET_POLL_MILLIS = 200L

/** Writes of a state that changes between its read and the write before it is named as kept. */
private const val FORGET_WRITES = 3

private const val NO_SERVICE = "No service to ask"
private const val SERVICE_GONE = "The service went away"

private val SESSION_ALIVE = setOf(TunnelState.CONNECTED, TunnelState.CONNECTING, TunnelState.RECONNECTING, TunnelState.WAITING)
private val SESSION_SHOWN = SESSION_ALIVE + TunnelState.DISCONNECTING

/** Binding is a seam: an unstarted service answers a bind without auto-create with silence, no test double has it. */
internal interface ServiceBinder {
    /** False when the system refused the binding. */
    fun bind(owner: ServiceOwner, connection: ServiceConnection, flags: Int): Boolean

    fun unbind(connection: ServiceConnection)
}

private class ContextServiceBinder(private val context: Context) : ServiceBinder {
    override fun bind(owner: ServiceOwner, connection: ServiceConnection, flags: Int): Boolean =
        context.bindService(Intent(context, owner.serviceClass), connection, flags)

    override fun unbind(connection: ServiceConnection) = context.unbindService(connection)
}

private class PendingStart(val config: HandedStart, val family: TunnelFamily) {
    val done = CompletableDeferred<Unit>()
}

/** Both owners stay the channel's until the new one says it is up: a stop meanwhile goes to each. */
private class HandOver(val from: ServiceOwner, val to: ServiceOwner) {
    val succeeded = CompletableDeferred<Boolean>()

    /** Stopped already, by hand or by its own death: a failure has nothing left to stop. */
    var targetDone = false

    /** The engine went away before the answer: whatever came of it is the services' to settle, not this wait's. */
    var abandoned = false
}

private class Queued(val action: ServiceAction, val data: Bundle?)

/** A network's rule moved the session. Until the new owner raises it, a failure gives it back to the old one. */
private class Follow(val from: ServiceOwner, val to: ServiceOwner, val back: Boolean = false)

/**
 * Dart's tunnel commands as messages to the service of the engine process, and the service's
 * events as the status and statistics streams. Everything here belongs to the main thread.
 */
class TunnelPlugin : FlutterPlugin, ActivityAware, TunnelHostApi,
    PluginRegistry.ActivityResultListener, PluginRegistry.RequestPermissionsResultListener {

    /** One service the channel is attached to, its replies come to a messenger of its own. */
    private inner class Attachment(val owner: ServiceOwner, service: IBinder) {
        val sender = MessengerSender(owner.serviceClass.simpleName, Messenger(service), onDead = { onTargetDead(this) })
        val replies = Messenger(Handler(Looper.getMainLooper()) { message ->
            when {
                attachment === this -> onEvent(message)
                // A process left behind closes its last session after the window has moved on.
                message.what == ServiceEvent.SESSION_CLOSED.ordinal -> onSessionClosed(owner, message.peekData())
            }
            true
        })
    }

    private inner class Binding(val owner: ServiceOwner) : ServiceConnection {
        override fun onServiceConnected(name: ComponentName?, service: IBinder?) {
            if (bindings[owner] !== this || service == null) return
            attach(this, service)
        }

        override fun onServiceDisconnected(name: ComponentName?) {
            if (bindings[owner] !== this) return
            onServiceGone(this)
        }

        override fun onBindingDied(name: ComponentName?) {
            if (bindings[owner] !== this) return
            onBindingLost(this)
        }

        override fun onNullBinding(name: ComponentName?) {
            if (bindings[owner] !== this) return
            onNullBound(this)
        }
    }

    private var context: Context? = null
    private var stateChannel: EventChannel? = null
    private var statisticsChannel: EventChannel? = null
    private var stateSink: EventChannel.EventSink? = null
    private var statisticsSink: EventChannel.EventSink? = null
    private var probeClient: XrayProbeClient? = null

    /** The session's question each caller's batch went as. */
    private val sessionProbes = mutableMapOf<Long, Bundle>()
    private var reachability: UnderlyingReachability? = null
    private var tethering: TetheringWatch? = null
    // The system's VPN settings change always-on and lockdown without a word to the service.
    private val window = PluginWindow(permissions = this, results = this, resumed = ::requestStatusFromService)
    private val mainHandler = Handler(Looper.getMainLooper())

    private val bindings = linkedMapOf<ServiceOwner, Binding>()
    private var attachment: Attachment? = null

    /** Started by this channel and bound with auto-create, not yet attached. */
    private var launching: ServiceOwner? = null
    private val queued = mutableListOf<Queued>()

    private var snapshot: Map<String, Any> = emptyStatus(TunnelState.UNKNOWN, Reachability.UNKNOWN)
    private var snapshotAt = SystemClock.elapsedRealtime()
    private var lastState = TunnelState.UNKNOWN
    private var lastSessionId = 0L

    private var pendingStart: PendingStart? = null

    /** A dialog open on the window answers whichever start waits when it closes: a second one would take its result. */
    private var consentAsked = false

    /** The service whose binding was lost, until it attaches again: it may run on. */
    private var lost: ServiceOwner? = null

    /** Moved by every stop, so a start that sealed its config meanwhile knows it was overtaken. */
    private var stops = 0L

    /** Changes reach the service in the order they were asked, whichever is sealed faster. */
    private val editSeals = Mutex()
    private var notificationsQueued = false
    private var switchHeldBy: ServiceOwner? = null
    private var handOnTunnel = false

    /** The window's last choice, told again to every service attached: one bound later never heard it. */
    private var saveLogs: Bundle? = null
    private var handOver: HandOver? = null
    private var following: Follow? = null

    private val questions = ServiceQuestion.entries.associateWith { PendingQuestions() }

    /** Each process's sessions as of its last closed one, kept past its death, as a restarted process knows none. */
    private val closedSessions = mutableMapOf<ServiceOwner, String>()

    @VisibleForTesting
    internal var binder: ServiceBinder? = null

    /** Robolectric's `startForegroundService` never refuses, so a test refuses through this. */
    @VisibleForTesting
    internal var startOwner: (Context, ServiceOwner, Intent.() -> Unit) -> Boolean = ::startTunnelService

    /** Robolectric's `VpnManager` never refuses to remove the profile. */
    @VisibleForTesting
    internal var releaseProfile: (Context) -> Boolean = ::releaseIkev2Profile
    internal var configRecord: ConfigRecord = SealedConfigRecord

    @VisibleForTesting
    internal var stopOwner: (Context, ServiceOwner, Boolean) -> Unit = ::stopTunnelService

    @VisibleForTesting
    internal var wallClock: () -> Long = System::currentTimeMillis

    /** Robolectric has no keystore to seal with. */
    @VisibleForTesting
    internal var handoff: () -> ConfigHandoff = { Prefs.configHandoff }

    /** A test seals on its own thread, so the call it awaits ends within one pass of the looper. */
    @VisibleForTesting
    internal var sealing: CoroutineContext = Dispatchers.IO

    /** A test holds the read of the state file to move the binding meanwhile. */
    @VisibleForTesting
    internal var readTunnelState: suspend () -> TunnelStateDocument = { TunnelStateFile.readOrThrow() }

    @VisibleForTesting
    internal var neighbourAddresses: () -> List<NeighbourAddress> = ::lanAddresses

    private val isAttached: Boolean get() = attachment?.sender?.messenger != null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val appContext = binding.applicationContext
        context = appContext
        if (binder == null) binder = ContextServiceBinder(appContext)
        probeClient = XrayProbeClient(appContext)
        reachability = UnderlyingReachability(appContext, onLinks = ::onLinksChanged) { republish() }
        tethering = TetheringWatch(appContext, ::onLinksChanged)
        TunnelHostApi.setUp(binding.binaryMessenger, this)
        stateChannel = EventChannel(binding.binaryMessenger, STATE_CHANNEL).apply {
            setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink) = onStateListen(events)

                override fun onCancel(arguments: Any?) = onStateCancel()
            })
        }
        statisticsChannel = EventChannel(binding.binaryMessenger, STATISTICS_CHANNEL).apply {
            setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink) = onStatisticsListen(events)

                override fun onCancel(arguments: Any?) = onStatisticsCancel()
            })
        }
        bindToRunning()
        followHeldSystemSession(appContext)
    }

    /** The system's IKEv2 session outlives the process that followed it, and the window brings that process back. */
    private fun followHeldSystemSession(context: Context) {
        if (!systemIkev2Held(context) || isTunnelProcessAlive(context, ServiceOwner.IKEV2)) return
        Log.i(TAG, "The system holds an IKEv2 session no process follows; starting its service")
        if (!startOwner(context, ServiceOwner.IKEV2) {}) Log.w(TAG, "The IKEv2 service did not start")
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        denyPendingStart("The app detached from the engine")
        handOver?.abandoned = true
        finishHandOver(false)
        probeClient?.close()
        probeClient = null
        reachability?.unbind()
        reachability = null
        tethering?.unbind()
        tethering = null
        unbindAll()
        lost = null
        TunnelHostApi.setUp(binding.binaryMessenger, null)
        stateChannel?.setStreamHandler(null)
        statisticsChannel?.setStreamHandler(null)
        stateChannel = null
        statisticsChannel = null
        stateSink = null
        statisticsSink = null
        context = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) = window.take(binding)

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = window.take(binding)

    // The consent dialog answers the recreated window, so a waiting start outlives this.
    override fun onDetachedFromActivityForConfigChanges() = window.release()

    override fun onDetachedFromActivity() {
        window.release()
        consentAsked = false
        denyPendingStart("The window went away before the consent was answered")
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != CONSENT_REQUEST) return false
        consentAsked = false
        val pending = pendingStart
        pendingStart = null
        if (resultCode == Activity.RESULT_OK) {
            askForNotifications()
            pending?.let(::finishStart)
        } else {
            Log.w(TAG, "The VPN consent was refused")
            pending?.config?.drop(handoff())
            pending?.done?.completeExceptionally(FlutterError(ErrorCode.PERMISSION_DENIED.wire, "The VPN consent was refused"))
        }
        return true
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray): Boolean {
        if (requestCode != NOTIFICATION_REQUEST) return false
        // The service shows its notification only from the next change of state otherwise.
        if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
            attachment?.sender?.send(ServiceAction.NOTIFICATION_PERMISSION_GRANTED)
        }
        return true
    }

    /** Opening the app must never create the VPN process: without auto-create only a running service connects. */
    private fun bindToRunning() {
        if (isAttached) return
        ServiceOwner.entries.forEach { bind(it, autoCreate = false) }
    }

    private fun bind(owner: ServiceOwner, autoCreate: Boolean) {
        if (bindings.containsKey(owner)) return
        val serviceBinder = binder ?: return
        val binding = Binding(owner)
        // Above the client: the system kills the window's process before the tunnel's.
        val flags = if (autoCreate) Context.BIND_AUTO_CREATE or Context.BIND_ABOVE_CLIENT else 0
        val bound = try {
            serviceBinder.bind(owner, binding, flags)
        } catch (e: SecurityException) {
            false
        }
        if (bound) {
            bindings[owner] = binding
            return
        }
        Log.unexpected(TAG, Unexpected.BIND_REFUSED, "The system would not bind ${owner.serviceClass.simpleName}")
        unbindQuietly(binding)
    }

    private fun unbindQuietly(binding: Binding) {
        try {
            binder?.unbind(binding)
        } catch (e: IllegalArgumentException) {
            Log.d(TAG, "Nothing to unbind from ${binding.owner.serviceClass.simpleName}")
        }
    }

    private fun attach(binding: Binding, service: IBinder) {
        bindings.values.filter { it !== binding }.forEach(::unbindQuietly)
        bindings.keys.retainAll(setOf(binding.owner))
        val attached = Attachment(binding.owner, service)
        attachment = attached
        if (lost == binding.owner) lost = null
        if (following?.back == true) following = null
        endLaunch()
        if (!register(attached)) registerLater(attached, attempt = 2)
        saveLogs?.let { attached.sender.send(ServiceAction.SET_SAVE_LOGS, it) }
        val waiting = queued.toList()
        queued.clear()
        waiting.forEach { attached.sender.send(it.action, it.data, attached.replies) }
        tellStatisticsWish()
        attached.sender.send(ServiceAction.REQUEST_STATUS, null, attached.replies)
    }

    private fun register(attached: Attachment): Boolean = attached.sender.send(
        ServiceAction.REGISTER_CLIENT,
        Bundle().apply { putString(ChannelKeys.CLIENT_NAME, ChannelKeys.SCREEN_CLIENT) },
        attached.replies
    )

    /** The snapshot asked meanwhile may already be stale, so a registration taken late asks again. */
    private fun registerLater(attached: Attachment, attempt: Int) {
        mainHandler.postDelayed({
            if (attachment !== attached || !isAttached) return@postDelayed
            when {
                register(attached) -> attached.sender.send(ServiceAction.REQUEST_STATUS, null, attached.replies)
                attempt < REGISTER_ATTEMPTS -> registerLater(attached, attempt + 1)
                else -> {
                    Log.w(TAG, "${attached.owner.serviceClass.simpleName} took no registration; binding again")
                    unbindAll()
                    lost = attached.owner
                    bindToRunning()
                }
            }
        }, REGISTER_RETRY_MILLIS)
    }

    /** Every question in flight fails as unanswered. */
    private fun detach() {
        attachment?.sender?.messenger = null
        attachment = null
        mainHandler.removeCallbacks(statisticsRetry)
        questions.values.forEach { it.failAll(SERVICE_GONE) }
    }

    private fun unbindAll() {
        if (bindings.isEmpty() && attachment == null) return
        val attached = attachment
        if (attached != null && isAttached) {
            attached.sender.send(ServiceAction.UNREGISTER_CLIENT, null, attached.replies)
        }
        detach()
        bindings.values.forEach(::unbindQuietly)
        bindings.clear()
        if (queued.isNotEmpty()) Log.d(TAG, "${queued.size} commands for a service that never attached are dropped")
        queued.clear()
        endLaunch()
        following = null
        mainHandler.removeCallbacks(followOverdue)
    }

    private fun onServiceGone(binding: Binding) {
        val attached = attachment
        if (attached == null || attached.owner != binding.owner) {
            bindings.remove(binding.owner)
            unbindQuietly(binding)
            bindToRunning()
            return
        }
        Log.w(TAG, "${binding.owner.serviceClass.simpleName} went away")
        leaveDead()
    }

    private fun onBindingLost(binding: Binding) {
        Log.unexpected(TAG, Unexpected.BINDING_DIED, "The binding to ${binding.owner.serviceClass.simpleName} died")
        if (attachment?.owner == binding.owner) {
            lost = binding.owner
            detach()
        }
        bindings.remove(binding.owner)
        unbindQuietly(binding)
        bindToRunning()
    }

    /** The service hands nothing over, and binding again would be answered the same. */
    private fun onNullBound(binding: Binding) {
        Log.unexpected(TAG, Unexpected.BIND_REFUSED, "${binding.owner.serviceClass.simpleName} gave the binding nothing")
        bindings.remove(binding.owner)
        unbindQuietly(binding)
        if (launching == binding.owner) abandonLaunch("The tunnel service gave the channel nothing to talk to")
    }

    private fun launch(owner: ServiceOwner) {
        launching = owner
        mainHandler.removeCallbacks(launchOverdue)
        mainHandler.postDelayed(launchOverdue, ATTACH_DEADLINE_MILLIS)
    }

    private fun endLaunch() {
        launching = null
        mainHandler.removeCallbacks(launchOverdue)
    }

    private val launchOverdue = Runnable {
        if (!isAttached) abandonLaunch("The tunnel service was not attached in time")
    }

    /** A service running with no channel to it holds a tunnel nobody sees or stops. */
    private fun abandonLaunch(reason: String) {
        val owner = launching ?: return
        Log.w(TAG, reason)
        endLaunch()
        queued.clear()
        bindings.remove(owner)?.let(::unbindQuietly)
        context?.let { stopOwner(it, owner, false) }
        stateSink?.error(ErrorCode.SERVICE_UNAVAILABLE.wire, reason, null)
        publish(TunnelState.DISCONNECTED, emptyStatus(TunnelState.DISCONNECTED, currentNetwork()))
    }

    private fun onTargetDead(dead: Attachment) {
        if (attachment !== dead) return
        leaveDead()
    }

    /** Detached ahead of [unbindAll], which sends UNREGISTER_CLIENT to a service still attached. */
    private fun leaveDead() {
        engineGone()
        detach()
        unbindAll()
        bindToRunning()
    }

    /** A process of an engine may die without a word. Dart hears it here, ahead of the «disconnected» it explains. */
    private fun engineGone() {
        handOver?.let {
            it.targetDone = true
            finishHandOver(false)
            return
        }
        if (lastState !in SESSION_SHOWN) return
        if (lastState in SESSION_ALIVE) stateSink?.error(ErrorCode.ENGINE_STOPPED.wire, "The engine process stopped", null)
        publish(TunnelState.DISCONNECTED, emptyStatus(TunnelState.DISCONNECTED, currentNetwork()))
    }

    /** Sent at once when attached, between a launch and the attachment kept for it. */
    private fun command(action: ServiceAction, data: Bundle? = null) {
        deliver(action, data)
    }

    /** False only when the attached service is alive and did not take it: a dead one is reported by its loss. */
    private fun deliver(action: ServiceAction, data: Bundle? = null): Boolean {
        val attached = attachment
        if (attached != null && isAttached) {
            return attached.sender.send(action, data, attached.replies) || attachment !== attached
        }
        if (launching != null) queued += Queued(action, data)
        return true
    }

    /** The window's transition is the service's to end, and a command it never took leaves it waiting otherwise. */
    private fun undelivered(what: String): Nothing {
        requestStatusFromService()
        throw FlutterError(ErrorCode.SERVICE_UNAVAILABLE.wire, "The tunnel service did not take the $what")
    }

    private fun onEvent(message: Message) {
        val event = ServiceEvent.of(message.what)
        if (event == null) {
            Log.w(TAG, "An unknown event ${message.what} is skipped")
            return
        }
        val data: Bundle? = message.peekData()
        when (event) {
            ServiceEvent.STATUS_CHANGED, ServiceEvent.STATUS -> data?.let(::onStatus)
            ServiceEvent.STATISTICS -> data?.let { statisticsSink?.success(TunnelStatistics.of(it).toMap()) }
            ServiceEvent.ERROR -> onError(data ?: Bundle())
            ServiceEvent.SESSION_CLOSED -> attachment?.owner?.let { onSessionClosed(it, data) }
            else -> {
                val question = ServiceQuestion.answeredBy(event) ?: return
                val reply = data ?: return
                if (!reply.containsKey(question.requestKey)) return
                questions.getValue(question).answer(reply.getInt(question.requestKey), reply)
            }
        }
    }

    private fun onStatus(status: Bundle) {
        val state = TunnelState.of(status)
        val movedTo = status.getString(ChannelKeys.SESSION_MOVED_TO)?.let(ServiceOwner::ofClassName)
        val from = attachment?.owner
        if (movedTo != null && handOver == null && from != null && movedTo != from) {
            follow(from, movedTo)
            return
        }
        following?.takeIf { !it.back }?.let { follow ->
            when (state) {
                TunnelState.CONNECTED -> following = null
                // The old owner raises its session again once told, its status is the one to show.
                TunnelState.DISCONNECTED -> {
                    goBack(follow)
                    return
                }
                else -> Unit
            }
        }
        if (handOver != null) {
            // The old session stays on screen until the new one is up.
            when (state) {
                TunnelState.CONNECTED -> finishHandOver(true)
                TunnelState.DISCONNECTED -> {
                    finishHandOver(false)
                    return
                }
                else -> return
            }
        }
        lastSessionId = status.getLong(ChannelKeys.SESSION_ID)
        publish(state, statusMap(status, currentNetwork(), neighbourAddresses))
    }

    /** A network's rule moved the session to another process, which only it started: the channel goes after it. */
    private fun follow(from: ServiceOwner, to: ServiceOwner) {
        Log.i(TAG, "The session moved to ${to.serviceClass.simpleName}")
        unbindAll()
        following = Follow(from, to)
        awaitRunning(to)
    }

    /** Until the old owner attaches, a stop reaches it only by a start intent. */
    private fun goBack(follow: Follow) {
        Log.w(TAG, "${follow.to.serviceClass.simpleName} did not raise the session it was moved to")
        unbindAll()
        following = Follow(follow.from, follow.to, back = true)
        awaitRunning(follow.from)
    }

    private fun awaitRunning(owner: ServiceOwner) {
        bind(owner, autoCreate = false)
        mainHandler.removeCallbacks(followOverdue)
        mainHandler.postDelayed(followOverdue, ATTACH_DEADLINE_MILLIS)
    }

    private val followOverdue = Runnable {
        if (isAttached) return@Runnable
        following = null
        if (lastState in SESSION_SHOWN) publish(TunnelState.DISCONNECTED, emptyStatus(TunnelState.DISCONNECTED, currentNetwork()))
        bindToRunning()
    }

    private fun onSessionClosed(owner: ServiceOwner, data: Bundle?) {
        val told = data?.getString(ChannelKeys.SESSIONS) ?: return
        closedSessions[owner] = SessionHistory.merged(listOfNotNull(told, closedSessions[owner]))
    }

    private fun onError(error: Bundle) {
        val code = error.getString(ChannelKeys.ERROR_CODE) ?: ErrorCode.TUNNEL_ERROR.wire
        val text = error.getString(ChannelKeys.ERROR).orEmpty()
        Log.e(TAG, "The service failed with $code: $text")
        if (handOver != null) {
            finishHandOver(false)
            return
        }
        stateSink?.error(code, text, null)
    }

    private fun publish(state: TunnelState, status: Map<String, Any>) {
        snapshot = status
        snapshotAt = SystemClock.elapsedRealtime()
        lastState = state
        stateSink?.success(status)
    }

    private fun carriedSnapshot(): Map<String, Any> = carriedClock(snapshot, SystemClock.elapsedRealtime() - snapshotAt)

    /** The stored snapshot again, with the network of now, without waiting for the tunnel to change. */
    private fun republish() {
        val network = LinkedHashMap(snapshot).apply { put(STATUS_NETWORK, currentNetwork().wireName) }
        snapshot = withNeighbourAddresses(network, neighbourAddresses)
        stateSink?.success(carriedSnapshot())
    }

    /** The service tells no change of the phone's own addresses, which a shared port is reached at. */
    private fun onLinksChanged() {
        val refreshed = withNeighbourAddresses(snapshot, neighbourAddresses)
        if (refreshed === snapshot) return
        snapshot = refreshed
        stateSink?.success(carriedSnapshot())
    }

    private fun currentNetwork(): Reachability {
        val watched = reachability?.answer ?: Reachability.UNKNOWN
        if (watched != Reachability.UNKNOWN) return watched
        return context?.activeReachability() ?: Reachability.UNKNOWN
    }

    private fun onStateListen(events: EventChannel.EventSink) {
        stateSink = events
        reachability?.bind()
        tethering?.bind()
        republish()
        requestStatusFromService()
    }

    private fun onStateCancel() {
        stateSink = null
        reachability?.unbind()
        tethering?.unbind()
    }

    private fun onStatisticsListen(events: EventChannel.EventSink) {
        statisticsSink = events
        tellStatisticsWish()
    }

    private fun onStatisticsCancel() {
        statisticsSink = null
        tellStatisticsWish()
    }

    /** The wish of now, told again until the attached service takes it: one that missed the end of it counts on. */
    private fun tellStatisticsWish() {
        mainHandler.removeCallbacks(statisticsRetry)
        val attached = attachment?.takeIf { isAttached } ?: return
        val wish = Bundle().apply { putBoolean(ChannelKeys.SEND_STATISTICS, statisticsSink != null) }
        if (attached.sender.send(ServiceAction.SEND_STATISTICS, wish, attached.replies) || attachment !== attached) return
        mainHandler.postDelayed(statisticsRetry, STATISTICS_RETRY_MILLIS)
    }

    private val statisticsRetry = Runnable { tellStatisticsWish() }

    private fun sendIfAttached(action: ServiceAction, data: Bundle? = null) {
        val attached = attachment ?: return
        attached.sender.send(action, data, attached.replies)
    }

    private fun requestStatusFromService() = sendIfAttached(ServiceAction.REQUEST_STATUS)

    override suspend fun start(config: String) {
        val document = try {
            JSONObject(config)
        } catch (e: JSONException) {
            null
        }
        val family = document?.let { TunnelFamily.of(it.optString("protocol")) }
        if (document == null || family == null) {
            Log.e(TAG, "A start was refused: the config names no family")
            throw FlutterError(ErrorCode.INVALID_CONFIG.wire, "The config names no tunnel family")
        }
        if (pendingStart != null) {
            throw FlutterError(ErrorCode.ALREADY_RUNNING.wire, "A start is still waiting for the VPN consent")
        }
        val stopsBefore = stops
        val handed = seal { HandedStart.of(it, config) }
        if (stops != stopsBefore) {
            handed.drop(handoff())
            return
        }
        if (pendingStart != null) {
            handed.drop(handoff())
            throw FlutterError(ErrorCode.ALREADY_RUNNING.wire, "A start is still waiting for the VPN consent")
        }
        // A session that only listens on a port never establishes an interface.
        val portSession = proxyProfileOf(document) != null
        val consent = if (portSession) null else consentIntent()
        if (consent == null) {
            if (!portSession) askForNotifications()
            connect(handed, family)
            return
        }
        val activity = window.activity
        if (activity == null) {
            handed.drop(handoff())
            throw FlutterError(ErrorCode.PERMISSION_DENIED.wire, "The VPN consent needs a window to ask from")
        }
        val pending = PendingStart(handed, family)
        if (!consentAsked) {
            try {
                activity.startActivityForResult(consent, CONSENT_REQUEST)
            } catch (e: ActivityNotFoundException) {
                Log.e(TAG, "The VPN consent dialog did not open")
                handed.drop(handoff())
                throw FlutterError(ErrorCode.PERMISSION_DENIED.wire, "The VPN consent dialog did not open")
            }
            consentAsked = true
        }
        pendingStart = pending
        pending.done.await()
    }

    /** The keystore seals a long site list for tens of milliseconds. */
    private suspend fun <T : HandedConfig> seal(pack: (ConfigHandoff) -> T?): T =
        withContext(sealing) { pack(handoff()) }
            ?: throw FlutterError(ErrorCode.REQUEST_TOO_LARGE.wire, "The config could not be sealed and is too long to send")

    /** Only in answer to a request to connect: with consent given, `prepare` takes the VPN from another app. */
    private fun consentIntent(): Intent? = context?.let { VpnService.prepare(it) }

    private fun finishStart(pending: PendingStart) {
        try {
            connect(pending.config, pending.family)
            pending.done.complete(Unit)
        } catch (e: FlutterError) {
            pending.done.completeExceptionally(e)
        }
    }

    private fun denyPendingStart(reason: String) {
        val pending = pendingStart ?: return
        pendingStart = null
        Log.w(TAG, reason)
        pending.config.drop(handoff())
        pending.done.completeExceptionally(FlutterError(ErrorCode.PERMISSION_DENIED.wire, reason))
    }

    /** Once per installation, after the VPN consent, as two translucent system dialogs stacked are unreadable. */
    private fun askForNotifications() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        val appContext = context ?: return
        if (window.activity == null) return
        val permission = Manifest.permission.POST_NOTIFICATIONS
        if (ContextCompat.checkSelfPermission(appContext, permission) == PackageManager.PERMISSION_GRANTED) return
        if (Prefs.ui.read<Boolean>(Prefs.NOTIFICATION_PERMISSION_ASKED)) return
        if (notificationsQueued) return
        notificationsQueued = true
        mainHandler.post {
            notificationsQueued = false
            // A window gone before the post leaves the request to the next start.
            val activity = window.activity ?: return@post
            Prefs.ui.write(Prefs.NOTIFICATION_PERMISSION_ASKED, true)
            activity.requestPermissions(arrayOf(permission), NOTIFICATION_REQUEST)
        }
    }

    private fun connect(config: HandedStart, family: TunnelFamily) {
        val byHand = handOnTunnel
        handOnTunnel = false
        val heldBy = switchHeldBy
        switchHeldBy = null
        val attached = attachment?.takeIf { isAttached }
        val holder = heldBy?.takeIf { it == attached?.owner }
        if (attached != null && attached.owner == family.owner) {
            val taken = attached.sender.send(ServiceAction.CONNECT, config.putInto(Bundle()).apply {
                putBoolean(ChannelKeys.BY_HAND, byHand)
            }, attached.replies)
            if (!taken) {
                config.drop(handoff())
                undelivered("start")
            }
            return
        }
        // Two Go runtimes in one process crash at once, so each engine has its own and the old session goes down.
        if (attached != null && holder == null) attached.sender.send(ServiceAction.DISCONNECT, null, attached.replies)
        val since = holder?.let { connectedSince() }
        unbindAll()
        val appContext = context ?: throw FlutterError(ErrorCode.SERVICE_UNAVAILABLE.wire, "The channel is detached")
        lost?.takeIf { it != family.owner }?.let { stopOwner(appContext, it, false) }
        lost = null
        val started = startOwner(appContext, family.owner) {
            putSession(config, since)
            putExtra(TunnelExtras.BY_HAND, byHand)
            holder?.let { putExtra(TunnelExtras.HELD_BY, it.className) }
        }
        if (!started) {
            config.drop(handoff())
            bindToRunning()
            throw FlutterError(ErrorCode.SERVICE_UNAVAILABLE.wire, "The tunnel service was not started")
        }
        bind(family.owner, autoCreate = true)
        if (!bindings.containsKey(family.owner)) {
            stopOwner(appContext, family.owner, false)
            bindToRunning()
            throw FlutterError(ErrorCode.SERVICE_UNAVAILABLE.wire, "The tunnel service could not be bound")
        }
        launch(family.owner)
    }

    /** `elapsedRealtime` the current session came up at, which every process shares, null where unknown. */
    private fun connectedSince(): Long? {
        if (lastState != TunnelState.CONNECTED) return null
        val connectedFor = snapshot[STATUS_CONNECTED_FOR] as? Long ?: return null
        if (connectedFor <= 0L) return null
        return (snapshotAt - connectedFor).takeIf { it > 0L }
    }

    override fun stop(switching: Boolean) {
        stops++
        pendingStart?.let {
            pendingStart = null
            it.config.drop(handoff())
            it.done.complete(Unit)
        }
        switchHeldBy = if (switching) attachment?.takeIf { isAttached }?.owner else null
        val unbound = launching?.takeIf { !isAttached }
        val handing = handOver
        val follow = following
        following = null
        lost?.let { owner -> context?.let { stopOwner(it, owner, switching) } }
        lost = null
        // Either owner may end up holding the session, and the new one may not be attached yet.
        follow?.takeIf { !it.back }?.let { context?.let { appContext -> stopOwner(appContext, it.from, false) } }
        when {
            handing != null -> {
                context?.let { appContext ->
                    stopOwner(appContext, handing.from, false)
                    stopOwner(appContext, handing.to, false)
                }
                handing.targetDone = true
                finishHandOver(false)
                publish(TunnelState.DISCONNECTED, emptyStatus(TunnelState.DISCONNECTED, currentNetwork()))
            }
            follow != null && !isAttached -> {
                context?.let { stopOwner(it, if (follow.back) follow.from else follow.to, switching) }
                publish(TunnelState.DISCONNECTED, emptyStatus(TunnelState.DISCONNECTED, currentNetwork()))
            }
            isAttached || unbound != null -> {
                // Queued as well, for an attachment that still comes: a second stop finds nothing up.
                unbound?.let { owner -> context?.let { stopOwner(it, owner, switching) } }
                if (!deliver(ServiceAction.DISCONNECT, Bundle().apply { putBoolean(ChannelKeys.SWITCHING, switching) })) {
                    undelivered("stop")
                }
            }
            else -> publish(TunnelState.DISCONNECTED, emptyStatus(TunnelState.DISCONNECTED, currentNetwork()))
        }
    }

    override fun pause(untilMillis: Long) {
        if (untilMillis <= wallClock()) throw FlutterError(ErrorCode.INVALID_CONFIG.wire, "The pause ends in the past")
        if (!isAttached && launching == null) throw FlutterError(ErrorCode.SERVICE_UNAVAILABLE.wire, "No service to pause")
        // The system raises an always-on VPN again within seconds.
        if (snapshot[STATUS_ALWAYS_ON] == true) {
            throw FlutterError(ErrorCode.PAUSE_UNAVAILABLE.wire, "An always-on VPN cannot pause")
        }
        if (!deliver(ServiceAction.PAUSE, Bundle().apply { putLong(ChannelKeys.PAUSED_UNTIL, untilMillis) })) {
            undelivered("pause")
        }
    }

    override fun resumeNow() {
        if (!deliver(ServiceAction.RESUME)) undelivered("return")
    }

    override fun setPortHopping(plan: PortHoppingCall?) {
        val band = plan?.let {
            HopBand(it.from.toInt(), it.to.toInt(), it.minPeriodSeconds.toInt(), it.maxPeriodSeconds.toInt(), it.settleForSeconds.toInt())
        } ?: HopBand.NONE
        command(ServiceAction.PORT_HOPPING, Bundle().apply { putIntArray(ChannelKeys.PORT_HOPPING, band.packed()) })
    }

    override fun setTrafficCover(cover: TrafficCoverCall?) {
        val chosen = cover?.let {
            TrafficCover(
                it.mode,
                it.minSize.toInt(),
                it.maxSize.toInt(),
                it.minPeriodMillis.toInt(),
                it.maxPeriodMillis.toInt(),
                it.quietForMillis.toInt(),
                it.targets.joinToString(",")
            )
        } ?: TrafficCover.NONE
        command(ServiceAction.TRAFFIC_COVER, Bundle().apply {
            putString(ChannelKeys.TRAFFIC_COVER_MODE, chosen.mode)
            putIntArray(ChannelKeys.TRAFFIC_COVER, chosen.packed())
            putString(ChannelKeys.TRAFFIC_COVER_TARGETS, chosen.targets)
        })
    }

    override fun setDualPath(mode: String) =
        command(ServiceAction.DUAL_PATH, Bundle().apply { putString(ChannelKeys.DUAL_PATH, mode) })

    override fun retrySecondChannel() = command(ServiceAction.RETRY_SECOND_CHANNEL)

    override fun shareAddresses(): List<NeighbourAddressCall> =
        neighbourAddresses().map { NeighbourAddressCall(it.address, it.transport) }

    override fun forgetAutoBypass() = command(ServiceAction.FORGET_AUTO_BYPASS)

    override fun forgetAutoBypassName(name: String) =
        command(ServiceAction.FORGET_AUTO_BYPASS, Bundle().apply { putString(ChannelKeys.AUTO_BYPASS_NAME, name) })

    override fun holdNetworkRules() {
        if (!isAttached && launching == null) {
            handOnTunnel = true
            return
        }
        command(ServiceAction.HOLD_NETWORK_RULES)
    }

    // The next start carries the rules in its config.
    override fun forgetAppsLetThrough(taken: Map<String, Long>) {
        val entries = Bundle().apply { taken.forEach(::putLong) }
        val data = Bundle().apply { putBundle(ChannelKeys.APPS_LET_THROUGH, entries) }
        if (!deliver(ServiceAction.FORGET_APPS_LET_THROUGH, data)) undelivered("pauses taken")
    }

    /** Sealed as a config is: every entry holds the whole config of its server. */
    override suspend fun setNetworkServers(entries: String): Boolean {
        val attached = attachment?.takeIf { isAttached } ?: return false
        val stopsBefore = stops
        val session = lastSessionId
        val handed = seal { HandedConfig.of(it, entries) }
        if (stops != stopsBefore || attachment !== attached || lastSessionId != session) {
            Log.i(TAG, "The session changed while the servers of networks were sealed; they are not sent")
            handed.drop(handoff())
            return false
        }
        return askHanding(ServiceQuestion.NETWORK_SERVERS, NETWORK_SERVERS_DEADLINE_MILLIS, handed, ChannelKeys.NETWORK_SERVERS)
            ?.getBoolean(ChannelKeys.NETWORK_SERVERS_TAKEN) == true
    }

    override suspend fun setServerCircle(entries: String): Boolean =
        askOrNull(ServiceQuestion.SERVER_CIRCLE, NETWORK_SERVERS_DEADLINE_MILLIS, Bundle().apply {
            putString(ChannelKeys.SERVER_CIRCLE, entries)
        })?.getBoolean(ChannelKeys.SERVER_CIRCLE_TAKEN) == true

    override suspend fun admitProxyGuest(guest: ProxyGuestCall): Boolean =
        askOrNull(ServiceQuestion.PROXY_GUEST, PROXY_GUEST_DEADLINE_MILLIS, Bundle().apply {
            putString(ChannelKeys.PROXY_GUEST_ID, guest.id)
            putString(ChannelKeys.PROXY_GUEST_USER, guest.user)
            putString(ChannelKeys.PROXY_GUEST_PASSWORD, guest.password)
            putLong(ChannelKeys.PROXY_GUEST_MILLIS, guest.lifetimeMillis)
            putBoolean(ChannelKeys.PROXY_GUEST_LOCAL_NETWORK, guest.localNetwork)
        })?.getBoolean(ChannelKeys.PROXY_GUEST_TAKEN) == true

    override suspend fun revokeProxyGuest(id: String): Boolean =
        askOrNull(ServiceQuestion.PROXY_GUEST_END, PROXY_GUEST_DEADLINE_MILLIS, Bundle().apply {
            putString(ChannelKeys.PROXY_GUEST_ID, id)
        })?.getBoolean(ChannelKeys.PROXY_GUEST_TAKEN) == true

    /** The network half reaches Dart even when nobody is there to answer the tunnel half. */
    override fun requestStatus() {
        requestStatusFromService()
        republish()
    }

    /** Fails at once without a service rather than waiting out the deadline: «nobody» is not «no answer». */
    private suspend fun ask(
        question: ServiceQuestion,
        deadlineMillis: Long,
        data: Bundle,
        to: Attachment? = attachment?.takeIf { isAttached }
    ): Bundle {
        val attached = to ?: throw NoAnswerException(NO_SERVICE, expired = false)
        val table = questions.getValue(question)
        return table.ask(deadlineMillis) { number ->
            data.putInt(question.requestKey, number)
            if (!attached.sender.send(question.action, data, attached.replies)) table.fail(number, NO_SERVICE)
        }
    }

    private suspend fun askOrNull(
        question: ServiceQuestion,
        deadlineMillis: Long,
        data: Bundle,
        to: Attachment? = attachment?.takeIf { isAttached }
    ): Bundle? = try {
        ask(question, deadlineMillis, data, to)
    } catch (e: NoAnswerException) {
        Log.d(TAG, "${question.name.lowercase()}: ${e.message}")
        null
    }

    private suspend fun askHanding(
        question: ServiceQuestion,
        deadlineMillis: Long,
        handed: HandedConfig,
        inlineKey: String,
        data: Bundle = Bundle()
    ): Bundle? = try {
        askOrNull(question, deadlineMillis, handed.putInto(data, inlineKey))
    } finally {
        handed.drop(handoff())
    }

    override suspend fun explainRoute(name: String, addresses: List<String>, app: String?): String? {
        val answer = askOrNull(ServiceQuestion.ROUTE, ROUTE_DEADLINE_MILLIS, Bundle().apply {
            putString(ChannelKeys.ROUTE_NAME, name)
            putStringArrayList(ChannelKeys.ROUTE_ADDRESSES, ArrayList(addresses))
            app?.let { putString(ChannelKeys.ROUTE_APP, it) }
        }) ?: return null
        answer.getString(ChannelKeys.ERROR)?.let { throw FlutterError(ErrorCode.TUNNEL_ERROR.wire, it) }
        return answer.getString(ChannelKeys.ROUTE_ANSWER)
    }

    override suspend fun probeResolver(address: String, datagram: Boolean): Boolean? {
        val answer = askOrNull(ServiceQuestion.RESOLVER, RESOLVER_DEADLINE_MILLIS, Bundle().apply {
            putString(ChannelKeys.RESOLVER_ADDRESS, address)
            putBoolean(ChannelKeys.RESOLVER_DATAGRAM, datagram)
        }) ?: return null
        // Without the key the engine cannot ask.
        if (!answer.containsKey(ChannelKeys.RESOLVER_ANSWERED)) return null
        return answer.getBoolean(ChannelKeys.RESOLVER_ANSWERED)
    }

    override suspend fun checkResolver(address: String, transport: String): String? =
        askOrNull(ServiceQuestion.RESOLVER_CHECK, RESOLVER_CHECK_DEADLINE_MILLIS, Bundle().apply {
            putString(ChannelKeys.RESOLVER_CHECK_ADDRESS, address)
            putString(ChannelKeys.RESOLVER_CHECK_TRANSPORT, transport)
        })?.getString(ChannelKeys.RESOLVER_VERDICT)

    override suspend fun recentNames(): List<String>? =
        askOrNull(ServiceQuestion.NAMES, NAMES_DEADLINE_MILLIS, Bundle())?.getStringArrayList(ChannelKeys.NAMES)

    override suspend fun compareResolvers(name: String, tunnelResolver: String): String? =
        askOrNull(ServiceQuestion.COMPARE, COMPARE_DEADLINE_MILLIS, Bundle().apply {
            putString(ChannelKeys.COMPARE_NAME, name)
            putString(ChannelKeys.COMPARE_RESOLVER, tunnelResolver)
        })?.getString(ChannelKeys.COMPARE_ANSWER)

    override suspend fun reconfigure(config: String): ReconfigureAnswer {
        val unknown = ReconfigureAnswer(applied = false, flowsDropped = false)
        val family = TunnelFamily.ofConfig(config) ?: return unknown
        val attached = attachment?.takeIf { isAttached }
        if (attached != null && attached.owner != family.owner && lastState == TunnelState.CONNECTED && handOver == null) {
            val taken = handOver(config, family, attached)
            return ReconfigureAnswer(applied = taken, flowsDropped = taken, waitsFor = if (taken) null else LiveWait.SERVER)
        }
        val stopsBefore = stops
        val session = lastSessionId
        val handed = editSeals.withLock { seal { HandedConfig.of(it, config) } }
        // Zero is a session lowered meanwhile, whose service keeps the change for the return.
        if (stops != stopsBefore || attachment !== attached || lastSessionId != session && lastSessionId != 0L) {
            Log.i(TAG, "The session changed while its change was sealed; it is not sent")
            handed.drop(handoff())
            return unknown
        }
        val answer = askHanding(
            ServiceQuestion.RECONFIGURE,
            RECONFIGURE_DEADLINE_MILLIS,
            handed,
            ChannelKeys.RECONFIGURE_CONFIG,
            Bundle().apply { putLong(ChannelKeys.SESSION_ID, session) }
        ) ?: return unknown
        return ReconfigureAnswer(
            applied = answer.getBoolean(ChannelKeys.RECONFIGURED),
            flowsDropped = answer.getBoolean(ChannelKeys.RECONFIGURE_FLOWS_DROPPED),
            waitsFor = answer.getString(ChannelKeys.RECONFIGURE_WAITS_FOR),
        )
    }

    override suspend fun probeXray(
        documents: List<String>,
        timeoutMillis: Long,
        atOnce: Long,
        aroundTunnel: Boolean,
        freezeHost: String?,
        batch: Long
    ): String {
        if (!aroundTunnel) {
            val client = probeClient ?: throw FlutterError(ErrorCode.SERVICE_UNAVAILABLE.wire, "The channel is detached")
            return client.probe(documents, timeoutMillis.toInt(), atOnce.toInt(), freezeHost, batch)
        }
        if (documents.isEmpty()) return "[]"
        val question = XrayProbeRequest(documents, timeoutMillis.toInt(), atOnce.toInt(), freezeHost.orEmpty()).putInto(Bundle())
        sessionProbes[batch] = question
        return try {
            askSession(question, probeWaves(documents.size, atOnce.toInt()) * timeoutMillis)
        } finally {
            sessionProbes.remove(batch)
        }
    }

    override suspend fun reachServer(doors: List<String>, document: String?, timeoutMillis: Long, aroundTunnel: Boolean): String {
        val asked = XrayProbeRequest(listOfNotNull(document), timeoutMillis.toInt(), atOnce = 1, freezeHost = "", doors = doors)
        if (aroundTunnel) return askSession(asked.putInto(Bundle()), reachMillis(asked))
        val client = probeClient ?: throw FlutterError(ErrorCode.SERVICE_UNAVAILABLE.wire, "The channel is detached")
        return client.reach(asked)
    }

    private suspend fun askSession(question: Bundle, timeoutMillis: Long): String {
        val answer = try {
            ask(ServiceQuestion.XRAY, timeoutMillis + SESSION_PROBE_MARGIN_MILLIS, question)
        } catch (e: NoAnswerException) {
            Log.d(TAG, "xray: ${e.message}")
            if (e.expired) cancelSessionProbe(question)
            throw FlutterError(ErrorCode.TUNNEL_ERROR.wire, e.message)
        }
        answer.getString(ChannelKeys.ERROR)?.let { throw FlutterError(ErrorCode.TUNNEL_ERROR.wire, it) }
        return answer.getString(ChannelKeys.PROBE_ANSWERS)
            ?: throw FlutterError(ErrorCode.TUNNEL_ERROR.wire, "The session answered no probes")
    }

    override suspend fun cancelXrayProbe(batch: Long) {
        probeClient?.cancel(batch)
        sessionProbes[batch]?.let(::cancelSessionProbe)
    }

    /** The probe's cores hold their sockets to the end of its batches unless told nobody waits. */
    private fun cancelSessionProbe(question: Bundle) {
        val attached = attachment?.takeIf { isAttached } ?: return
        val data = Bundle().apply { putInt(ChannelKeys.PROBE_REQUEST, question.getInt(ChannelKeys.PROBE_REQUEST)) }
        attached.sender.send(ServiceAction.CANCEL_XRAY_PROBE, data, attached.replies)
    }

    override suspend fun validateXray(document: String): String? {
        val client = probeClient ?: throw FlutterError(ErrorCode.SERVICE_UNAVAILABLE.wire, "The channel is detached")
        return client.validate(document)
    }

    /** The new service raises its session while the old one still holds its own, and lets the old one go itself. */
    private suspend fun handOver(config: String, family: TunnelFamily, held: Attachment): Boolean {
        val stopsBefore = stops
        val session = lastSessionId
        val handed = seal { HandedStart.of(it, config) }
        if (stops != stopsBefore || attachment !== held || lastSessionId != session || handOver != null) {
            Log.i(TAG, "The session changed while its hand-over was sealed; nothing is started")
            handed.drop(handoff())
            return false
        }
        val from = held.owner
        val running = HandOver(from, family.owner)
        handOver = running
        val since = connectedSince()
        unbindAll()
        val appContext = context
        val started = appContext != null && startOwner(appContext, family.owner) {
            putSession(handed, since)
            putExtra(TunnelExtras.HAND_OVER_FROM, from.className)
            putExtra(TunnelExtras.HAND_OVER_SESSION, session)
        }
        if (started) bind(family.owner, autoCreate = true) else handed.drop(handoff())
        if (!bindings.containsKey(family.owner)) finishHandOver(false)
        val succeeded = withTimeoutOrNull(HAND_OVER_DEADLINE_MILLIS) { running.succeeded.await() } ?: false
        if (handOver === running) handOver = null
        if (succeeded || running.abandoned) return succeeded
        Log.w(TAG, "The session was not handed over to ${family.owner.serviceClass.simpleName}")
        // Unconfirmed, the new session is this attempt's alone, and left up it would take the old one down later.
        if (started && !running.targetDone) stopOwner(appContext, family.owner, false)
        // Whichever service holds the session in the end answers this.
        unbindAll()
        bindToRunning()
        return false
    }

    private fun finishHandOver(succeeded: Boolean) {
        val running = handOver ?: return
        handOver = null
        running.succeeded.complete(succeeded)
    }

    override suspend fun resolveServer(host: String, resolvers: List<String>): List<String> {
        val appContext = context ?: throw FlutterError(ErrorCode.TUNNEL_ERROR.wire, "The channel is detached")
        return withContext(Dispatchers.IO) {
            try {
                EngineProcess.load(appContext)
                // The window's process has no tunnel to keep the sockets out of.
                lookupServerEncrypted(host, resolvers) { true }.mapNotNull { it.hostAddress }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Log.e(TAG, "The server's addresses were not found: ${e.javaClass.simpleName}")
                throw FlutterError(ErrorCode.TUNNEL_ERROR.wire, e.javaClass.simpleName)
            }
        }
    }

    /** The engine processes learn the choice by message, not from the settings file. */
    override fun setSaveLogs(enabled: Boolean, untilMillis: Long, limitBytes: Long) {
        Log.setSaving(enabled, untilMillis, limitBytes)
        val choice = Bundle().apply {
            putBoolean(ChannelKeys.SAVE_LOGS, enabled)
            putLong(ChannelKeys.SAVE_LOGS_UNTIL, untilMillis)
            putLong(ChannelKeys.SAVE_LOGS_LIMIT, limitBytes)
        }
        saveLogs = choice
        command(ServiceAction.SET_SAVE_LOGS, choice)
    }

    override fun isSavingLogs(): Boolean = Log.isSaving

    override suspend fun getLogs(): PlatformLogsMessage {
        val logs = offThePlatformThread(ErrorCode.TUNNEL_ERROR.wire, TAG) { Log.collect() }
        return PlatformLogsMessage(logs.header, logs.own, logs.ownBytes, logs.system, logs.cutOlder)
    }

    override suspend fun clearLogs() {
        val cleared = offThePlatformThread(ErrorCode.TUNNEL_ERROR.wire, TAG) { Log.clear() }
        if (!cleared) throw FlutterError(ErrorCode.LOG_NOT_CLEARED.wire, "The log was not cleared for every process")
    }

    /** The reset asked the session to stop. What any of the three keeps is named back rather than passed over. */
    override suspend fun forgetSession() {
        val appContext = context ?: throw FlutterError(ErrorCode.TUNNEL_ERROR.wire, "The channel is detached")
        val (profileGone, configGone) = offThePlatformThread(ErrorCode.TUNNEL_ERROR.wire, TAG) {
            releaseProfile(appContext) to Prefs.forgetLastConfig()
        }
        val kept = buildList {
            if (!profileGone) add("the IKEv2 profile")
            if (!configGone) add("the last config")
            if (!forgetServerOnceDown(appContext)) add("the server in the state file")
        }
        if (kept.isNotEmpty()) throw FlutterError(ErrorCode.TUNNEL_ERROR.wire, "Still kept: ${kept.joinToString()}")
    }

    /** A running service forgets for itself: only it knows that its session is down and what its pause returns to. */
    override suspend fun forgetServers(serverIds: List<String>) {
        if (isAttached || launching != null) {
            val data = Bundle().apply { putStringArrayList(ChannelKeys.SERVER_IDS, ArrayList(serverIds)) }
            if (!deliver(ServiceAction.FORGET_SERVERS, data)) undelivered("deleted servers")
            return
        }
        val appContext = context ?: throw FlutterError(ErrorCode.TUNNEL_ERROR.wire, "The channel is detached")
        val seen = stateOrFail()
        // With no service running, a session up is a system one the provisioned profile raised.
        if (!appContext.isDown(seen)) return
        val configGone = offThePlatformThread(ErrorCode.TUNNEL_ERROR.wire, TAG) {
            val revision = configRecord.revision()
            val document = configRecord.read()
            if (document != ConfigDocument.NONE && !document.leadsToAny(serverIds.toSet())) return@offThePlatformThread null
            val profileGone = TunnelFamily.ofConfig(document.accepted.text) != TunnelFamily.IKEV2 || releaseProfile(appContext)
            configRecord.write(ConfigDocument.NONE, revision) && profileGone
        } ?: return
        val serverGone = forgetServerOf(appContext, seen)
        if (!configGone || !serverGone) throw FlutterError(ErrorCode.TUNNEL_ERROR.wire, "Still kept: the last config of a deleted server")
    }

    /** The record is read whatever the state file says: a service may have found it shut and hidden the name in the file alone. */
    override suspend fun hideServerName(hidden: Boolean) {
        if (isAttached || launching != null) {
            val data = Bundle().apply { putBoolean(ChannelKeys.SERVER_NAME_HIDDEN, hidden) }
            if (!deliver(ServiceAction.HIDE_SERVER_NAME, data)) undelivered("hidden server name")
            return
        }
        val amended = offThePlatformThread(ErrorCode.TUNNEL_ERROR.wire, TAG) {
            val revision = configRecord.revision()
            val document = configRecord.read()
            val next = document.hidingServerName(hidden)
            next == document || configRecord.write(next, revision)
        }
        if (!amended || !TunnelStateFile.hideServerName(hidden)) {
            throw FlutterError(ErrorCode.TUNNEL_ERROR.wire, "The hidden server name was not written")
        }
    }

    private suspend fun stateOrFail(): TunnelStateDocument = try {
        readTunnelState()
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        throw FlutterError(ErrorCode.TUNNEL_ERROR.wire, "The tunnel state was not read: ${e.javaClass.simpleName}")
    }

    private fun Context.isDown(document: TunnelStateDocument): Boolean =
        settledStateOf(document).let { it == TunnelState.DISCONNECTED || it == TunnelState.UNKNOWN }

    /** The tile and the widget raise what the state file names. A session raised since [seen] keeps its own. */
    private suspend fun forgetServerOf(context: Context, seen: TunnelStateDocument): Boolean {
        repeat(FORGET_WRITES) {
            val found = stateOrFail()
            if (found.session != seen.session || !context.isDown(found)) return true
            if (TunnelStateFile.replace(found) { it.forgotten() } != null) return true
        }
        return false
    }

    /** A session still stopping writes its server again, so the document is cleared once nothing runs it. */
    private suspend fun forgetServerOnceDown(context: Context): Boolean {
        val deadline = SystemClock.elapsedRealtime() + FORGET_WAIT_MILLIS
        while (true) {
            val seen = try {
                readTunnelState()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Log.w(TAG, "The tunnel state was not read: ${e.javaClass.simpleName}")
                null
            }
            if (seen != null && seen.serverName == null && seen.family == null) return true
            val down = seen != null && (seen.state == TunnelState.DISCONNECTED || seen.family?.let { context.sessionAlive(it) } != true)
            if (seen != null && down) {
                val cleared = TunnelStateFile.replace(seen) { it.forgotten() }
                if (cleared != null) return true
            }
            if (SystemClock.elapsedRealtime() >= deadline) return false
            delay(FORGET_POLL_MILLIS)
        }
    }

    override suspend fun diagnostics(): String {
        val appContext = context ?: throw FlutterError(ErrorCode.TUNNEL_ERROR.wire, "The channel is detached")
        val document = try {
            readTunnelState()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Log.e(TAG, "The tunnel state was not read: ${e.javaClass.simpleName}")
            null
        }
        val tunnel = carriedSnapshot()
        val network = currentNetwork()
        val attached = attachment?.takeIf { isAttached }
        val bound = attached?.owner
        val backing = bound?.serviceClass?.simpleName
        val asked = askOrNull(ServiceQuestion.SESSIONS, SESSIONS_DEADLINE_MILLIS, Bundle(), attached)?.getString(ChannelKeys.SESSIONS)
        val kept = closedSessions.values.toList()
        return offThePlatformThread(ErrorCode.TUNNEL_ERROR.wire, TAG) {
            val sessions = if (asked == null && kept.isEmpty()) null else SessionHistory.merged(listOfNotNull(asked) + kept)
            Diagnostics.collect(appContext, tunnel, network, backing, document, sessions)
        }
    }

    override fun systemRelease(): String = Build.VERSION.RELEASE

    override fun liveUpdatesSupported(): Boolean = supportsLiveUpdates()
}
