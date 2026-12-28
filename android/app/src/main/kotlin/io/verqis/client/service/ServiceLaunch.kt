package io.verqis.client.service

import android.app.ActivityManager
import android.app.ActivityManager.RunningAppProcessInfo
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Bundle
import androidx.core.content.ContextCompat
import androidx.core.content.getSystemService
import io.verqis.client.util.ConfigHandoff
import io.verqis.client.util.Log
import java.security.MessageDigest

private const val TAG = "ServiceLaunch"

/** The actions the services hear. */
object TunnelActions {
    /** Broadcast into the own package by the notification. */
    const val CONNECT = "io.verqis.client.action.connect"

    /** Broadcast into the own package by the notification and by remote control. */
    const val DISCONNECT = "io.verqis.client.action.disconnect"

    /** Broadcast into the own package by the notification. */
    const val RECONNECT = "io.verqis.client.action.reconnect"

    /** Broadcast into the own package by the notification. */
    const val NEXT_SERVER = "io.verqis.client.action.nextServer"

    /** Broadcast into the own package when the launcher's mark or, below Android 13, the app's language changed. */
    const val REDRAW_NOTIFICATION = "io.verqis.client.action.redrawNotification"

    /** Broadcast into the own package by the notice of a blocked app kept off the network. */
    const val LET_THROUGH = "io.verqis.client.action.letThrough"

    /** Broadcast by the alarm a pause sets. */
    const val PAUSE_OVER = "io.verqis.client.action.pauseOver"

    /** Broadcast into the own package by the widget, with [TunnelExtras.PAUSED_UNTIL]. */
    const val PAUSE = "io.verqis.client.action.pause"

    /** Broadcast into the own package by the widget, the tile and the notification during a pause. */
    const val RESUME = "io.verqis.client.action.resume"

    /** Broadcast into the own package by the notification of a wait for a network, and dropped once that is over. */
    const val CANCEL_WAIT = "io.verqis.client.action.cancelWait"

    /** Broadcast into the own package by the widget, with [TunnelExtras.SERVER_ID] of a server of the circle. */
    const val STEP_TO = "io.verqis.client.action.stepTo"

    /** Started on the old service by the new one at its first «connected». */
    const val HANDED_OVER = "io.verqis.client.action.handedOver"

    /** Started on the new service by the old one once it let the session go, with [TunnelExtras.SESSIONS]. */
    const val ADOPT_SESSIONS = "io.verqis.client.action.adoptSessions"

    /** Started on the service holding the switch by the one that took the session over. */
    const val RELEASE_HOLD = "io.verqis.client.action.releaseHold"

    /** Started on the service a network's rule switched away from, once the new owner's session is up or is not. */
    const val SWITCH_ANSWERED = "io.verqis.client.action.switchAnswered"

    /** Started by the channel on a service it launched and is not bound to yet. */
    const val STOP = "io.verqis.client.action.stop"
}

/** The extras a service is started with. */
object TunnelExtras {
    const val VPN_CONFIG = "VPN_CONFIG"

    /** [startOrigin] of the config the start carries: a redelivered start whose sealed config is gone still names it. */
    const val CONFIG_ORIGIN = "CONFIG_ORIGIN"
    const val HAND_OVER_FROM = "HAND_OVER_FROM"

    /** The session of [HAND_OVER_FROM] being taken over, named back with its [TunnelActions.HANDED_OVER]. */
    const val HAND_OVER_SESSION = "HAND_OVER_SESSION"

    /** The service that took the session over, named with its [TunnelActions.HANDED_OVER]. */
    const val HANDED_TO = "HANDED_TO"
    const val HELD_BY = "HELD_BY"

    /** The service a network's rule switched away from, and its attempt, which the answer names back. */
    const val SWITCHED_FROM = "SWITCHED_FROM"
    const val SWITCH_ATTEMPT = "SWITCH_ATTEMPT"
    const val SWITCH_FAILED = "SWITCH_FAILED"

    /** [SessionHistory.handedOn] of the service the session left. */
    const val SESSIONS = "SESSIONS"

    /** `elapsedRealtime` the session being taken over came up at: its clock goes on in the new process. */
    const val CONNECTED_SINCE = "CONNECTED_SINCE"
    const val BY_HAND = "BY_HAND"

    /** A start nobody pressed for: the rule of trusted networks is asked first, as for a start delivered again. */
    const val BY_ITSELF = "BY_ITSELF"
    const val AFTER_PERMISSION_CHECK = "AFTER_PERMISSION_CHECK"

    /** The service's ask for a consent, which the answer names back. A stop by hand since makes it stale. */
    const val CONSENT_ATTEMPT = "CONSENT_ATTEMPT"
    const val PROTOCOL = "PROTOCOL"
    const val SYSTEM_CONSENT = "SYSTEM_CONSENT"
    const val SWITCHING = "SWITCHING"

    /** The service a broadcast stop is for. Without it every service takes the stop. */
    const val OWNER = "OWNER"

    /** The session a stop from outside was pressed for. A start since is newer than the press and stays. */
    const val STOP_SESSION = "STOP_SESSION"

    /** The package [TunnelActions.LET_THROUGH] is for. */
    const val APP = "APP"

    /** Wall-clock millis, as the channel's pause carries them. */
    const val PAUSED_UNTIL = "PAUSED_UNTIL"
    const val SERVER_ID = "SERVER_ID"
}

/** A config on its way to another process: sealed under [name], or inline where nothing could seal it. */
open class HandedConfig protected constructor(val name: String?, private val inline: String?) {
    protected constructor(handed: HandedConfig) : this(handed.name, handed.inline)

    /** The name goes under [ChannelKeys.CONFIG_NAME] whatever [inlineKey] the text would take. */
    fun putInto(bundle: Bundle, inlineKey: String = ChannelKeys.VPN_CONFIG): Bundle {
        name?.let { bundle.putString(ChannelKeys.CONFIG_NAME, it) }
        inline?.let { bundle.putString(inlineKey, it) }
        return bundle
    }

    /** For a config that never reached the other process. */
    fun drop(handoff: ConfigHandoff) {
        name?.let(handoff::drop)
    }

    companion object {
        /**
         * The longest config handed over inline, in UTF-8. A parcel takes it as UTF-16, at most twice as long, and
         * the transaction carrying it with the rest of the intent is capped near 512 KB.
         */
        const val INLINE_BYTES = 200 * 1024

        /** Seals, so call it off the main thread. Null where nothing seals a config too long to go inline. */
        fun of(handoff: ConfigHandoff, config: String): HandedConfig? {
            val name = handoff.put(config)
            if (name == null) {
                if (config.toByteArray().size > INLINE_BYTES) {
                    Log.e(TAG, "Nothing seals the config and it is too long to go inline")
                    return null
                }
                Log.w(TAG, "Nothing seals the config; it goes inline")
            }
            return HandedConfig(name, config.takeIf { name == null })
        }
    }
}

/** A config a service is started with, under the [origin] that ties the start to it. */
class HandedStart private constructor(handed: HandedConfig, val origin: String) : HandedConfig(handed) {
    companion object {
        /** Seals and hashes, so call it off the main thread. Null as [HandedConfig.of] answers it. */
        fun of(handoff: ConfigHandoff, config: String): HandedStart? =
            HandedConfig.of(handoff, config)?.let { HandedStart(it, startOrigin(config)) }
    }
}

/** Ties a start to the config kept for it: the same start delivered again finds it, another start does not. */
fun startOrigin(config: String): String =
    MessageDigest.getInstance("SHA-256").digest(config.toByteArray()).joinToString("") { "%02x".format(it) }

/** A config as the process it was handed to finds it. */
sealed interface ReceivedConfig {
    data class Text(val text: String) : ReceivedConfig

    /** None was handed: a start raises the last accepted one. */
    data object Absent : ReceivedConfig

    /** Named, but the name no longer opens: never the last accepted one in its place. */
    data object Lost : ReceivedConfig
}

fun Bundle?.receivedConfig(handoff: ConfigHandoff, inlineKey: String = ChannelKeys.VPN_CONFIG): ReceivedConfig {
    this?.getString(ChannelKeys.CONFIG_NAME)?.let { name ->
        return handoff.read(name)?.let(ReceivedConfig::Text) ?: ReceivedConfig.Lost
    }
    return this?.getString(inlineKey)?.let(ReceivedConfig::Text) ?: ReceivedConfig.Absent
}

/** The config the started owner raises, and when the session it carries on came up, where one does. */
fun Intent.putSession(config: HandedStart, connectedSince: Long?): Intent {
    putExtras(config.putInto(Bundle(), TunnelExtras.VPN_CONFIG))
    putExtra(TunnelExtras.CONFIG_ORIGIN, config.origin)
    connectedSince?.takeIf { it > 0L }?.let { putExtra(TunnelExtras.CONNECTED_SINCE, it) }
    return this
}

/**
 * Starts [owner]'s service in the foreground. From the background Android 12 refuses with
 * `ForegroundServiceStartNotAllowedException`, an [IllegalStateException], and this returns false.
 */
fun startTunnelService(context: Context, owner: ServiceOwner, extras: Intent.() -> Unit = {}): Boolean {
    val intent = Intent(context, owner.serviceClass).apply(extras)
    return try {
        ContextCompat.startForegroundService(context, intent)
        true
    } catch (e: IllegalStateException) {
        Log.e(TAG, "${owner.className} was not started: ${e.javaClass.simpleName}")
        false
    } catch (e: SecurityException) {
        Log.e(TAG, "${owner.className} was not started: ${e.javaClass.simpleName}")
        false
    }
}

/**
 * Stops [owner]'s service before anything is bound to it. A start intent arrives after the one that launched the
 * service.
 * A broadcast may arrive before the service registered for it, so it is the fallback alone. False where only the broadcast went, which no process that is gone receives.
 */
fun stopTunnelService(context: Context, owner: ServiceOwner, switching: Boolean, session: Long = 0L): Boolean {
    val intent = Intent(context, owner.serviceClass)
        .setAction(TunnelActions.STOP)
        .putExtra(TunnelExtras.SWITCHING, switching)
        .putExtra(TunnelExtras.STOP_SESSION, session)
    try {
        context.startService(intent)
        return true
    } catch (e: IllegalStateException) {
        Log.w(TAG, "${owner.className} was not told to stop: ${e.javaClass.simpleName}; broadcasting")
    } catch (e: SecurityException) {
        Log.w(TAG, "${owner.className} was not told to stop: ${e.javaClass.simpleName}; broadcasting")
    }
    context.sendBroadcast(
        Intent(TunnelActions.DISCONNECT)
            .setPackage(context.packageName)
            .putExtra(TunnelExtras.OWNER, owner.className)
            .putExtra(TunnelExtras.STOP_SESSION, session)
            .putExtra(TunnelExtras.SWITCHING, switching)
    )
    return false
}

/** Without binding: a process of that name runs at least at the importance of a foreground service. */
fun isTunnelProcessAlive(context: Context, owner: ServiceOwner): Boolean {
    val manager = context.getSystemService<ActivityManager>() ?: return false
    val name = owner.processName(context)
    return manager.runningAppProcesses.orEmpty().any {
        it.processName == name && it.importance <= RunningAppProcessInfo.IMPORTANCE_FOREGROUND_SERVICE
    }
}

/** Not exported: the system reaches a dynamic receiver anyway, and an export would let any app send the action. */
fun Context.registerInternalReceiver(
    receiver: BroadcastReceiver,
    vararg actions: String,
    exported: Boolean = false,
    scheme: String? = null
) {
    val filter = IntentFilter().apply {
        actions.forEach(::addAction)
        scheme?.let(::addDataScheme)
    }
    val flags = if (exported) ContextCompat.RECEIVER_EXPORTED else ContextCompat.RECEIVER_NOT_EXPORTED
    ContextCompat.registerReceiver(this, receiver, filter, flags)
}

/** Tolerates a receiver that was never registered or is already gone. */
fun Context.unregisterInternalReceiver(receiver: BroadcastReceiver) {
    try {
        unregisterReceiver(receiver)
    } catch (e: IllegalArgumentException) {
        Log.d(TAG, "A receiver was not registered")
    }
}
