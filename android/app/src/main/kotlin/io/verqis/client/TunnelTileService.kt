package io.verqis.client

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Build
import android.os.IBinder
import android.os.SystemClock
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import io.verqis.client.protocol.TunnelState
import io.verqis.client.protocol.appName
import io.verqis.client.service.ServiceOwner
import io.verqis.client.service.TunnelActions
import io.verqis.client.service.TunnelExtras
import io.verqis.client.service.TunnelFamily
import io.verqis.client.service.TunnelService
import io.verqis.client.service.TunnelStateDocument
import io.verqis.client.service.TunnelStateFile
import io.verqis.client.service.isTunnelProcessAlive
import io.verqis.client.service.pauseLeftText
import io.verqis.client.service.stateLabel
import io.verqis.client.util.Log
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.conflate
import kotlinx.coroutines.launch

private const val TAG = "TunnelTileService"
private const val MINUTE_MILLIS = 60_000L

data class TileLook(val state: Int, val label: String, val subtitle: String?)

/** The server's name is the first thing a screen recording gives away, so an anonymous document shows the app's. */
fun tileLook(context: Context, document: TunnelStateDocument, settled: TunnelState, pauseLeftMillis: Long? = null): TileLook {
    val name = document.serverName?.takeIf { it.isNotEmpty() && !document.anonymous } ?: context.appName()
    val label = document.family?.let { "$name ${it.label}" } ?: name
    return when (settled) {
        TunnelState.CONNECTED -> TileLook(Tile.STATE_ACTIVE, label, null)
        TunnelState.DISCONNECTED, TunnelState.UNKNOWN ->
            TileLook(Tile.STATE_INACTIVE, label, pauseLeftMillis?.let { pauseLeftText(context.localized(), it) })
        TunnelState.CONNECTING, TunnelState.DISCONNECTING, TunnelState.RECONNECTING ->
            TileLook(Tile.STATE_UNAVAILABLE, label, stateLabel(context, settled))
        // The wait has no end of its own, so the tile stays pressable to end it.
        TunnelState.WAITING -> TileLook(Tile.STATE_ACTIVE, label, stateLabel(context, settled))
    }
}

/**
 * The quick settings tile, in a process of its own. Drawn from the state file rather than from the
 * service: the system creates the tile expecting a picture, and with the tunnel down there is
 * nothing to bind to. State and binding belong to the main thread.
 */
class TunnelTileService : TileService() {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var listening: Job? = null
    private var connection: ServiceConnection? = null
    private var bound: ServiceOwner? = null

    private val remote by lazy { RemoteTunnelControl(applicationContext) }

    // Some firmware throws from the tile service's own bind.
    override fun onBind(intent: Intent?): IBinder? = try {
        super.onBind(intent)
    } catch (e: Exception) {
        Log.e(TAG, "The tile was not bound: ${e.javaClass.simpleName}")
        null
    }

    override fun onDestroy() {
        unbind()
        scope.cancel()
        super.onDestroy()
    }

    override fun onStartListening() {
        super.onStartListening()
        listening?.cancel()
        listening = scope.launch {
            val document = TunnelStateFile.read()
            val owner = document.family?.owner
            if (owner != null && isTunnelProcessAlive(this@TunnelTileService, owner)) {
                bind(owner)
            } else if (document.state != TunnelState.DISCONNECTED && settledStateOf(document) == TunnelState.DISCONNECTED) {
                // A fresh «connecting» from remote control is a service still starting, not one that died.
                TunnelStateFile.replace(document) { it.copy(state = TunnelState.DISCONNECTED) }
            }
            TunnelStateFile.documents().conflate().collectLatest(::keepPainted)
        }
    }

    /** Painted again as each minute of a pause ends, which writes no document of its own. */
    private suspend fun keepPainted(document: TunnelStateDocument) {
        paint(document)
        while (pausedNow(document)) {
            val left = document.pausedUntil - SystemClock.elapsedRealtime()
            delay((left % MINUTE_MILLIS).takeIf { it > 0L } ?: minOf(left, MINUTE_MILLIS))
            paint(document)
        }
    }

    override fun onStopListening() {
        listening?.cancel()
        listening = null
        unbind()
        super.onStopListening()
    }

    override fun onClick() {
        super.onClick()
        if (isLocked) unlockAndRun(::press) else press()
    }

    private fun paint(document: TunnelStateDocument) {
        follow(document.family?.owner)
        val tile = qsTile ?: return
        val pauseLeft = (document.pausedUntil - SystemClock.elapsedRealtime()).takeIf { pausedNow(document) }
        val look = tileLook(this, document, settledStateOf(document), pauseLeft)
        tile.state = look.state
        tile.label = look.label
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) tile.subtitle = look.subtitle
        // The first update is swallowed often enough.
        tile.updateTile()
        tile.updateTile()
    }

    private fun press() {
        scope.launch {
            val document = remote.readState()
            when (document?.let(::settledStateOf)) {
                TunnelState.DISCONNECTED, TunnelState.UNKNOWN -> {
                    if (pausedNow(document)) {
                        tellService(TunnelActions.RESUME)
                        return@launch
                    }
                    val started = remote.start()
                    when (started.outcome) {
                        RemoteOutcome.NO_CONFIG -> openAndCollapse(appLaunchIntent())
                        RemoteOutcome.NO_CONSENT -> openAndCollapse(consentIntent(started.family))
                        else -> Unit
                    }
                }
                TunnelState.CONNECTED, TunnelState.WAITING -> remote.disconnect()
                // A press in the middle of a change is not taken.
                TunnelState.CONNECTING, TunnelState.DISCONNECTING, TunnelState.RECONNECTING -> Unit
                null -> openAndCollapse(appLaunchIntent())
            }
        }
    }

    private fun consentIntent(family: TunnelFamily?): Intent = Intent()
        .setComponent(ComponentName(packageName, TunnelService.CONSENT_ACTIVITY))
        .putExtra(TunnelExtras.PROTOCOL, family)

    private fun openAndCollapse(intent: Intent) {
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startActivityAndCollapse(PendingIntent.getActivity(this, 0, intent, PendingIntent.FLAG_IMMUTABLE))
        } else {
            @Suppress("DEPRECATION")
            @SuppressLint("StartActivityAndCollapseDeprecated") // the PendingIntent form is 34+ only
            startActivityAndCollapse(intent)
        }
    }

    /** The process the tile listens to is the one the document names now, not when the shade opened. */
    private fun follow(owner: ServiceOwner?) {
        if (owner == bound && connection != null) return
        unbind()
        if (owner != null && isTunnelProcessAlive(this, owner)) bind(owner)
    }

    /** Only to hear the tunnel's process die: no auto-create. */
    private fun bind(owner: ServiceOwner) {
        if (connection != null) return
        val binding = object : ServiceConnection {
            var connects = 0

            override fun onServiceConnected(name: ComponentName?, service: IBinder?) {
                connects++
                Log.d(TAG, "Bound to ${owner.serviceClass.simpleName}")
            }

            override fun onServiceDisconnected(name: ComponentName?) {
                if (connection !== this) return
                val diedAt = SystemClock.elapsedRealtime()
                val seenConnects = connects
                scope.launch { writeDown(owner, diedAt) { connects != seenConnects } }
            }

            override fun onBindingDied(name: ComponentName?) {
                if (connection !== this) return
                unbind()
                bind(owner)
            }
        }
        connection = binding
        bound = owner
        // Refused, it is dropped, so the next document of the same owner binds again.
        if (!bindService(Intent(this, owner.serviceClass), binding, Context.BIND_ABOVE_CLIENT)) {
            Log.w(TAG, "The system would not bind ${owner.serviceClass.simpleName}")
            unbind()
        }
    }

    /**
     * A document another engine, or a new session of this one, has written since is not this process's to end:
     * the system restarts an engine under the same binding, and its first write may come before the read.
     */
    private suspend fun writeDown(owner: ServiceOwner, diedAt: Long, reconnected: () -> Boolean) {
        val seen = TunnelStateFile.read()
        if (seen.family?.owner != owner || seen.writtenAt >= diedAt || reconnected()) return
        TunnelStateFile.replace(seen) { it.copy(state = TunnelState.DISCONNECTED) }
    }

    private fun unbind() {
        val binding = connection ?: return
        connection = null
        bound = null
        try {
            unbindService(binding)
        } catch (e: IllegalArgumentException) {
            Log.d(TAG, "Nothing to unbind")
        }
    }
}
