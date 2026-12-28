package io.verqis.client.protocol

import android.content.Context
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.os.Build
import android.os.SystemClock
import android.system.OsConstants
import io.verqis.client.util.Log
import java.net.InetAddress
import java.net.InetSocketAddress

private const val TAG = "FlowOwner"

/** What the platform returns for a connection it cannot attribute, [android.os.Process.INVALID_UID] is hidden. */
private const val INVALID_UID = -1

private const val LOOKUP_REFUSALS_EVERY_MS = 60_000L

/** The app behind a flow on the session's interface, as the system attributes the connection. */
class FlowOwners(private val connectivity: ConnectivityManager, private val packages: PackageManager) {
    private val lookupRefusals = FlowOwnerGuard.Tally(LOOKUP_REFUSALS_EVERY_MS, SystemClock::elapsedRealtime)

    /** Null where the system names no owner. */
    fun uidOf(protocol: Int, source: InetAddress, sourcePort: Long, target: InetAddress, targetPort: Long): Int? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        val uid = try {
            connectivity.getConnectionOwnerUid(
                protocol,
                InetSocketAddress(source, sourcePort.toInt()),
                InetSocketAddress(target, targetPort.toInt()),
            )
        } catch (e: SecurityException) {
            lookupRefusals.note()?.let { Log.w(TAG, "The owner lookup was refused for $it flows: ${e.message}") }
            INVALID_UID
        }
        return uid.takeIf { it != INVALID_UID }
    }

    /** Every package of [uid], empty where none is installed under it. */
    fun packagesOf(uid: Int): List<String> = packages.getPackagesForUid(uid)?.asList().orEmpty()

    companion object {
        /** Null below Android 10, which names no connection's owner. */
        fun of(context: Context): FlowOwners? {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
            val connectivity = context.getSystemService(ConnectivityManager::class.java) ?: return null
            return FlowOwners(connectivity, context.packageManager)
        }

        /** The protocol of the core's network name, null for one no connection is looked up by. */
        fun protocolOf(network: String): Int? = when (network) {
            "tcp" -> OsConstants.IPPROTO_TCP
            "udp" -> OsConstants.IPPROTO_UDP
            else -> null
        }
    }
}
