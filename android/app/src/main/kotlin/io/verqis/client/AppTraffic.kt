package io.verqis.client

import android.Manifest
import android.app.AppOpsManager
import android.app.usage.NetworkStats
import android.app.usage.NetworkStatsManager
import android.content.Context
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.os.Process
import androidx.core.content.getSystemService
import io.verqis.client.util.Log
import java.util.concurrent.ConcurrentHashMap

private const val TAG = "AppTraffic"

private const val DAY_MILLIS = 24 * 60 * 60 * 1000L

data class UidTraffic(val uid: Int, val received: Long, val sent: Long)

/** [rows] summed over [networkTypes]. A reading over other types does not subtract from it. */
data class TrafficReading(val networkTypes: Set<Int>, val rows: List<UidTraffic>)

/** «Usage access», without which [appTraffic] sees only this app. */
fun usageAccessGranted(context: Context): Boolean {
    val appOps = context.getSystemService<AppOpsManager>() ?: return false
    val mode = appOps.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), context.packageName)
    // MODE_DEFAULT defers to the permission, which some firmware grants that way.
    return when (mode) {
        AppOpsManager.MODE_ALLOWED -> true
        AppOpsManager.MODE_DEFAULT ->
            context.checkSelfPermission(Manifest.permission.PACKAGE_USAGE_STATS) == PackageManager.PERMISSION_GRANTED
        else -> false
    }
}

/** A reading short of a network type: summed anyway, it would not subtract from the last whole one. */
class IncompleteTrafficException(message: String) : IllegalStateException(message)

@Suppress("DEPRECATION")
private val TRANSPORTS = intArrayOf(ConnectivityManager.TYPE_WIFI, ConnectivityManager.TYPE_MOBILE)

/** The network types that have answered in this process. One that never has is taken for one the device lacks. */
private val answeredTransports: MutableSet<Int> = ConcurrentHashMap.newKeySet()

/**
 * Bytes by uid on Wi-Fi and mobile networks since [startMillis], without this app's own, which is the
 * tunnel carrying the others. The end lies a day ahead so the current bucket counts whole, as a bucket
 * cut by the window is interpolated. Each query asks the system to poll first, at most once in 15 seconds.
 */
fun appTraffic(context: Context, startMillis: Long): TrafficReading {
    val manager = context.getSystemService<NetworkStatsManager>() ?: return TrafficReading(emptySet(), emptyList())
    val end = System.currentTimeMillis() + DAY_MILLIS
    val own = Process.myUid()
    val readings = TRANSPORTS.associateWith { type ->
        try {
            Result.success(summaryOf(manager, type, startMillis, end, own))
        } catch (e: Exception) {
            // SecurityException without usage access, or a mobile query on a device with no radio.
            Log.w(TAG, "No summary for network type $type: $e")
            Result.failure(e)
        }
    }
    return wholeTraffic(readings, answeredTransports)
}

/** Every type in [readings] summed by uid, throws where one that [answered] before fails now, or none answers. */
internal fun wholeTraffic(readings: Map<Int, Result<List<UidTraffic>>>, answered: MutableSet<Int>): TrafficReading {
    readings.forEach { (type, reading) -> if (reading.isSuccess) answered += type }
    val failed = readings.filterValues { it.isFailure }.keys
    if (failed.size == readings.size) throw IncompleteTrafficException("No network type answered")
    if (failed.any(answered::contains)) throw IncompleteTrafficException("Network types $failed did not answer")
    val totals = HashMap<Int, LongArray>()
    for (reading in readings.values) {
        for (row in reading.getOrNull().orEmpty()) {
            val sums = totals.getOrPut(row.uid) { LongArray(2) }
            sums[0] += row.received
            sums[1] += row.sent
        }
    }
    return TrafficReading(
        readings.keys - failed,
        totals.map { (uid, sums) -> UidTraffic(uid, sums[0], sums[1]) },
    )
}

private fun summaryOf(manager: NetworkStatsManager, type: Int, startMillis: Long, end: Long, own: Int): List<UidTraffic> {
    val stats = manager.querySummary(type, null, startMillis, end)
    val rows = mutableListOf<UidTraffic>()
    try {
        val bucket = NetworkStats.Bucket()
        while (stats.getNextBucket(bucket)) {
            if (bucket.uid == own) continue
            rows += UidTraffic(bucket.uid, bucket.rxBytes, bucket.txBytes)
        }
    } finally {
        stats.close()
    }
    return rows
}
