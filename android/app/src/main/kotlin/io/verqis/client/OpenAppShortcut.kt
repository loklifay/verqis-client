package io.verqis.client

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.drawable.Icon
import androidx.core.graphics.drawable.toBitmap
import io.verqis.client.protocol.TunnelState
import io.verqis.client.service.TunnelExtras
import io.verqis.client.service.TunnelService
import io.verqis.client.service.TunnelStateFile
import io.verqis.client.util.Log
import kotlinx.coroutines.delay
import kotlinx.coroutines.withTimeoutOrNull
import java.util.concurrent.atomic.AtomicBoolean

private const val TAG = "OpenAppShortcut"

/** Carries no link: the grammar of `verqis://` has no word that opens an application. */
internal const val ACTION_OPEN_APP_SHORTCUT = "io.verqis.client.action.open_app"
private const val EXTRA_SERVER_ID = "io.verqis.client.extra.server_id"
private const val EXTRA_PACKAGE = "io.verqis.client.extra.package"
private const val OPEN_PREFIX = "open."
private const val ICON_PIXELS = 192
private const val POLL_MILLIS = 400L
private const val CONNECT_TIMEOUT_MILLIS = 45_000L

/** How one run of the shortcut ended. Only [OPENED] left the app started. */
internal enum class OpenAppOutcome {
    OPENED,
    APP_GONE,

    /** A session of another server is up, and a shortcut never switches it. */
    ANOTHER_SERVER,

    /** The server cannot be raised from here, the last session carried no way to it. */
    UNKNOWN_SERVER,

    /** The tunnel did not come up, in time or at all. */
    NOT_CONNECTED,

    /** The system's VPN dialog was opened instead, and the app waits for a second press. */
    CONSENT,

    /** An earlier press is still waiting, and this one is the second of a double tap. */
    ALREADY_RUNNING,

    /** The screen was left before the session came up. */
    LEFT
}

/** What a read of the tunnel's state says about a run, before it starts the tunnel. */
internal enum class OpenAppBefore { START, WAIT, ANOTHER_SERVER, BUSY }

/** What a read says while the run waits for the session. */
internal enum class OpenAppWhile { OPEN, WAIT, ANOTHER_SERVER, FAILED }

private val HELD_UP = setOf(TunnelState.CONNECTING, TunnelState.CONNECTED, TunnelState.RECONNECTING, TunnelState.WAITING)

internal fun openAppBefore(state: TunnelState, sessionServer: String?, wanted: String): OpenAppBefore = when {
    state in HELD_UP -> if (sessionServer == wanted) OpenAppBefore.WAIT else OpenAppBefore.ANOTHER_SERVER
    state == TunnelState.DISCONNECTING -> OpenAppBefore.BUSY
    else -> OpenAppBefore.START
}

internal fun openAppWhile(state: TunnelState, sessionServer: String?, wanted: String): OpenAppWhile = when {
    state in HELD_UP && sessionServer != wanted -> OpenAppWhile.ANOTHER_SERVER
    state == TunnelState.CONNECTED -> OpenAppWhile.OPEN
    state in HELD_UP -> OpenAppWhile.WAIT
    else -> OpenAppWhile.FAILED
}

/**
 * A pinned shortcut that raises its own server, waits for the session to be confirmed and only then starts an
 * application. Nothing here asks the service for more than a tile does: it reads the state file the service keeps.
 */
internal object OpenAppShortcut {

    /** The press that runs holds this, so a second one meanwhile ends at once and starts nothing. */
    private val running = AtomicBoolean(false)

    fun isLaunchable(context: Context, packageName: String): Boolean =
        context.packageManager.getLaunchIntentForPackage(packageName) != null

    /** False for a server or package left empty, or an application the launcher no longer has. Blocks. */
    fun pin(context: Context, id: String, serverId: String, packageName: String, label: String): Boolean {
        if (serverId.isEmpty() || packageName.isEmpty() || !isLaunchable(context, packageName)) return false
        // The launcher starts it as this app, so the activity needs no export, and no link names it.
        val intent = Intent(ACTION_OPEN_APP_SHORTCUT)
            .setComponent(ComponentName(context, CommandShortcutActivity::class.java))
            .putExtra(EXTRA_SERVER_ID, serverId)
            .putExtra(EXTRA_PACKAGE, packageName)
        return context.pinShortcut(OPEN_PREFIX + id, label, intent) { iconOf(context, packageName) }
    }

    /** The application's own icon, the app's one for an application the system cannot draw. */
    private fun iconOf(context: Context, packageName: String): Icon? = try {
        Icon.createWithBitmap(context.packageManager.getApplicationIcon(packageName).toBitmap(ICON_PIXELS, ICON_PIXELS))
    } catch (e: PackageManager.NameNotFoundException) {
        Log.w(TAG, "The application has no icon: ${e.javaClass.simpleName}")
        Icon.createWithResource(context, context.launcherIcon())
    }

    fun isOpenIntent(intent: Intent?): Boolean = intent?.action == ACTION_OPEN_APP_SHORTCUT

    /**
     * Runs the press the [intent] carries from [activity], which has to stay on screen until this returns.
     * [onWaiting] is told once the tunnel is being waited for.
     */
    suspend fun run(activity: Activity, intent: Intent, onWaiting: () -> Unit): OpenAppOutcome {
        val serverId = intent.getStringExtra(EXTRA_SERVER_ID)
        val packageName = intent.getStringExtra(EXTRA_PACKAGE)
        if (serverId.isNullOrEmpty() || packageName.isNullOrEmpty()) return OpenAppOutcome.UNKNOWN_SERVER
        if (!running.compareAndSet(false, true)) {
            Log.d(TAG, "A press is running already")
            return OpenAppOutcome.ALREADY_RUNNING
        }
        try {
            return connectAndOpen(activity, serverId, packageName, onWaiting)
        } finally {
            running.set(false)
        }
    }

    /** What the run reads of the tunnel: its state settled, and the server its session or last session carries. */
    internal var readSession: suspend (Context) -> Pair<TunnelState, String?> = { context ->
        val document = TunnelStateFile.read()
        context.settledStateOf(document) to document.serverId
    }

    private suspend fun connectAndOpen(
        activity: Activity,
        serverId: String,
        packageName: String,
        onWaiting: () -> Unit
    ): OpenAppOutcome {
        val launch = activity.packageManager.getLaunchIntentForPackage(packageName) ?: return OpenAppOutcome.APP_GONE
        val control = RemoteTunnelControl(activity)
        val (state, sessionServer) = readSession(activity)
        when (openAppBefore(state, sessionServer, serverId)) {
            OpenAppBefore.ANOTHER_SERVER -> return OpenAppOutcome.ANOTHER_SERVER
            OpenAppBefore.BUSY -> return OpenAppOutcome.NOT_CONNECTED
            OpenAppBefore.WAIT -> Unit
            OpenAppBefore.START -> {
                val started = if (sessionServer == serverId) control.start().outcome else control.startServer(serverId)
                when (started) {
                    RemoteOutcome.STARTING, RemoteOutcome.ALREADY_UP -> Unit
                    RemoteOutcome.NO_CONSENT -> {
                        openConsent(activity)
                        return OpenAppOutcome.CONSENT
                    }
                    RemoteOutcome.NO_CONFIG -> return OpenAppOutcome.UNKNOWN_SERVER
                    else -> return OpenAppOutcome.NOT_CONNECTED
                }
            }
        }
        onWaiting()
        val verdict = withTimeoutOrNull(CONNECT_TIMEOUT_MILLIS) { awaitSession(activity, serverId) }
        return when (verdict) {
            OpenAppWhile.OPEN -> open(activity, launch)
            OpenAppWhile.ANOTHER_SERVER -> OpenAppOutcome.ANOTHER_SERVER
            else -> OpenAppOutcome.NOT_CONNECTED
        }
    }

    /** Two reads of a down tunnel in a row end the wait: the first may be the file's own lag behind the start. */
    private suspend fun awaitSession(context: Context, serverId: String): OpenAppWhile {
        var failures = 0
        while (true) {
            delay(POLL_MILLIS)
            val (state, sessionServer) = readSession(context)
            when (val verdict = openAppWhile(state, sessionServer, serverId)) {
                OpenAppWhile.WAIT -> failures = 0
                OpenAppWhile.FAILED -> if (++failures >= 2) return verdict
                else -> return verdict
            }
        }
    }

    private suspend fun openConsent(activity: Activity) {
        val intent = Intent()
            .setComponent(ComponentName(activity.packageName, TunnelService.CONSENT_ACTIVITY))
            .putExtra(TunnelExtras.PROTOCOL, TunnelStateFile.read().family)
        try {
            activity.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        } catch (e: ActivityNotFoundException) {
            Log.w(TAG, "The VPN dialog did not open: ${e.javaClass.simpleName}")
        }
    }

    private fun open(activity: Activity, launch: Intent): OpenAppOutcome = if (activity.isFinishing) {
        OpenAppOutcome.LEFT
    } else try {
        // The shortcut's own activity is the one on screen, so the system lets it start another.
        activity.startActivity(launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        OpenAppOutcome.OPENED
    } catch (e: ActivityNotFoundException) {
        Log.w(TAG, "The application did not open: ${e.javaClass.simpleName}")
        OpenAppOutcome.APP_GONE
    }
}
