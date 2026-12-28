package io.verqis.client.ikev2

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.VpnManager
import android.net.VpnProfileState
import android.os.Build
import android.os.Process
import android.os.SystemClock
import androidx.annotation.MainThread
import androidx.annotation.RequiresApi
import io.verqis.client.protocol.CodedException
import io.verqis.client.protocol.ErrorCode
import io.verqis.client.protocol.FailureStage
import io.verqis.client.protocol.InterfaceBuilder
import io.verqis.client.protocol.TunnelEngine
import io.verqis.client.protocol.TunnelState
import io.verqis.client.protocol.TunnelStatistics
import io.verqis.client.util.Log
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

private const val TAG = "Ikev2"

/** The system reports no transition of its own, so a session coming up is asked after. */
private const val RAISE_POLL_MILLIS = 500L
private const val HELD_POLL_MILLIS = 5_000L

/** A session just started reads as down until the system has picked it up. */
private const val START_GRACE_MILLIS = 5_000L

fun systemIkev2Available(context: Context): Boolean =
    Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
        context.packageManager.hasSystemFeature(PackageManager.FEATURE_IPSEC_TUNNELS)

/** Whether the system holds this app's profile up or raising, whether or not a process still follows it. */
fun systemIkev2Held(context: Context): Boolean =
    Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
        context.getSystemService(VpnManager::class.java)?.provisionedVpnProfileState.held()

/** Stops the profile where no process follows a session to stop it through. */
fun stopProvisionedIkev2(context: Context) {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
    try {
        context.getSystemService(VpnManager::class.java)?.stopProvisionedVpnProfile()
    } catch (e: SecurityException) {
        Log.w(TAG, "The profile would not stop: ${e.message}")
    }
}

@RequiresApi(Build.VERSION_CODES.TIRAMISU)
private fun VpnProfileState?.held(): Boolean =
    this != null && (state == VpnProfileState.STATE_CONNECTED || state == VpnProfileState.STATE_CONNECTING)

/**
 * Always-on prefers a provisioned profile to the app's own service, so one left behind would
 * raise IKEv2 in place of the chosen protocol. False when one may still be there.
 */
fun releaseIkev2Profile(context: Context): Boolean {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return true
    return try {
        context.getSystemService(VpnManager::class.java)?.deleteProvisionedVpnProfile()
        true
    } catch (e: SecurityException) {
        Log.w(TAG, "The provisioned profile could not be removed: ${e.message}")
        false
    }
}

/**
 * Provisions what [config] describes and returns the system's consent screen while that profile is
 * not yet allowed, or null once it is.
 */
fun provisionIkev2Profile(context: Context, config: JSONObject): Intent? {
    if (!systemIkev2Available(context) || Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
        throw CodedException(ErrorCode.SYSTEM_TUNNEL_UNAVAILABLE)
    }
    val manager = context.getSystemService(VpnManager::class.java)
        ?: throw CodedException(ErrorCode.SYSTEM_TUNNEL_UNAVAILABLE)
    val profile = try {
        Ikev2Config.of(config).profile()
    } catch (e: Ikev2CredentialsException) {
        throw CodedException(ErrorCode.IKE_CREDENTIALS, e.message, e)
    }
    return manager.provisionVpnProfile(profile)
}

/** Android raises the tunnel itself. This provisions the profile and follows what it does. */
class Ikev2 : TunnelEngine() {

    private var manager: VpnManager? = null
    private var watch: ConnectivityManager.NetworkCallback? = null
    private var poll: Job? = null
    private var startedAt = 0L

    /** Events name the session they belong to, one of a session that ended must not touch the next. */
    @Volatile
    private var sessionKey: String? = null

    /** Events that came while the key of a session being started was not yet known. */
    private var early: MutableList<Intent>? = null
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    override fun sample(): TunnelStatistics = TunnelStatistics.EMPTY

    override val isSystemTunnel: Boolean
        get() = true

    override val hasHandshake: Boolean
        get() = false

    override fun onInitialize(context: Context) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            manager = context.getSystemService(VpnManager::class.java)
        }
    }

    override suspend fun startTunnel(config: JSONObject, builder: InterfaceBuilder, protect: (Int) -> Boolean) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            throw CodedException(ErrorCode.SYSTEM_TUNNEL_UNAVAILABLE)
        }
        val manager = manager ?: throw CodedException(ErrorCode.SYSTEM_TUNNEL_UNAVAILABLE)
        withContext(Dispatchers.Main) {
            awaitKey()
            startedAt = SystemClock.elapsedRealtime()
            follow()
        }
        Log.d(TAG, "Start the provisioned profile")
        openSession { manager.startProvisionedVpnProfileSession() }
    }

    override fun stop() {
        Log.d(TAG, "Stop the provisioned profile")
        unfollow()
        sessionKey = null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            try {
                manager?.stopProvisionedVpnProfile()
            } catch (e: SecurityException) {
                Log.w(TAG, "The profile would not stop: ${e.message}")
            }
        }
        state.set(TunnelState.DISCONNECTED)
    }

    override fun profileConsent(config: JSONObject): Intent? = provisionIkev2Profile(context, config)

    override suspend fun restartTunnel(builder: InterfaceBuilder, protect: (Int) -> Boolean) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        Log.d(TAG, "Restart the provisioned profile")
        val manager = manager ?: return
        withContext(Dispatchers.Main) { awaitKey() }
        openSession {
            manager.stopProvisionedVpnProfile()
            startedAt = SystemClock.elapsedRealtime()
            manager.startProvisionedVpnProfileSession()
        }
    }

    @MainThread
    private fun awaitKey() {
        sessionKey = null
        early = mutableListOf()
    }

    /** What came before the key is judged by it once known. A start that failed has no events of its own. */
    private suspend fun openSession(start: () -> String) {
        val key = try {
            start()
        } catch (e: Exception) {
            withContext(Dispatchers.Main + NonCancellable) { early = null }
            throw e
        }
        withContext(Dispatchers.Main) {
            sessionKey = key
            val waiting = early.orEmpty()
            early = null
            waiting.forEach(::onSystemEvent)
        }
    }

    override fun adoptSystemSession(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return false
        val running = manager?.provisionedVpnProfileState
        if (running == null || !running.held()) return false
        Log.d(TAG, "The system holds a session up; following it")
        sessionKey = running.sessionId
        early = null
        state.set(TunnelState.CONNECTING)
        startedAt = SystemClock.elapsedRealtime()
        scope.launch { follow() }
        return true
    }

    override fun onSystemEvent(event: Intent) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        early?.let { waiting ->
            waiting += event
            return
        }
        val categories = event.categories.orEmpty()
        val key = event.getStringExtra(VpnManager.EXTRA_SESSION_KEY)
        if (key != null && key != sessionKey) {
            Log.d(TAG, "An event of another session is dropped: $categories")
            return
        }
        Log.d(TAG, "System event: $categories")
        when {
            VpnManager.CATEGORY_EVENT_DEACTIVATED_BY_USER in categories -> {
                unfollow()
                state.set(TunnelState.DISCONNECTED)
            }

            VpnManager.CATEGORY_EVENT_IKE_ERROR in categories ||
                VpnManager.CATEGORY_EVENT_NETWORK_ERROR in categories -> failed(event, categories)

            else -> scope.launch { refresh() }
        }
    }

    /** A recoverable error is retried by the system for as long as the profile runs. */
    @RequiresApi(Build.VERSION_CODES.TIRAMISU)
    private fun failed(event: Intent, categories: Set<String>) {
        val errorClass = event.getIntExtra(VpnManager.EXTRA_ERROR_CLASS, VpnManager.ERROR_CLASS_RECOVERABLE)
        val errorCode = event.getIntExtra(VpnManager.EXTRA_ERROR_CODE, -1)
        Log.w(TAG, "The session failed: class $errorClass, code $errorCode")
        if (errorClass == VpnManager.ERROR_CLASS_RECOVERABLE) {
            if (state.value == TunnelState.CONNECTED) state.set(TunnelState.RECONNECTING)
            return
        }
        val code = when {
            VpnManager.CATEGORY_EVENT_IKE_ERROR in categories -> ErrorCode.IKE_REFUSED
            errorCode == VpnManager.ERROR_CODE_NETWORK_PROTOCOL_TIMEOUT -> ErrorCode.HANDSHAKE_TIMEOUT
            else -> ErrorCode.TUNNEL_ERROR
        }
        stop()
        val stage = FailureStage.ENGINE_EXITED.takeIf { code == ErrorCode.TUNNEL_ERROR }
        reportError("IKEv2 session failed: class $errorClass, code $errorCode", code, stage)
    }

    @RequiresApi(Build.VERSION_CODES.TIRAMISU)
    private fun follow() {
        unfollow()
        poll = scope.launch {
            while (isActive) {
                if (watch == null) watch = watchVpn()
                refresh()
                delay(if (state.value == TunnelState.CONNECTED) HELD_POLL_MILLIS else RAISE_POLL_MILLIS)
            }
        }
    }

    /** Null while the system refuses the callback: the poll follows alone and asks again on its next turn. */
    @RequiresApi(Build.VERSION_CODES.TIRAMISU)
    private fun watchVpn(): ConnectivityManager.NetworkCallback? {
        val connectivity = context.getSystemService(ConnectivityManager::class.java) ?: return null
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) {
                if (capabilities.ownerUid == Process.myUid()) scope.launch { refresh() }
            }

            override fun onLost(network: Network) {
                scope.launch { refresh() }
            }
        }
        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_VPN)
            .removeCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
            .build()
        return try {
            connectivity.registerNetworkCallback(request, callback)
            callback
        } catch (e: RuntimeException) {
            Log.w(TAG, "The VPN network cannot be watched yet: ${e.javaClass.simpleName}")
            null
        }
    }

    private fun unfollow() {
        poll?.cancel()
        poll = null
        watch?.let { callback ->
            try {
                context.getSystemService(ConnectivityManager::class.java)?.unregisterNetworkCallback(callback)
            } catch (e: IllegalArgumentException) {
                Log.v(TAG, "The network callback was already gone")
            }
        }
        watch = null
    }

    private fun refresh() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        val current = state.value
        if (current == TunnelState.DISCONNECTING || current == TunnelState.DISCONNECTED) return
        when (manager?.provisionedVpnProfileState?.state) {
            VpnProfileState.STATE_CONNECTED -> announceUp()
            VpnProfileState.STATE_CONNECTING -> {
                if (current == TunnelState.CONNECTED) state.set(TunnelState.RECONNECTING)
            }

            VpnProfileState.STATE_FAILED -> {
                stop()
                reportError("The system gave the IKEv2 session up", ErrorCode.IKE_REFUSED)
            }

            else -> if (SystemClock.elapsedRealtime() - startedAt > START_GRACE_MILLIS) {
                Log.d(TAG, "The system holds no session")
                unfollow()
                state.set(TunnelState.DISCONNECTED)
            }
        }
    }
}
