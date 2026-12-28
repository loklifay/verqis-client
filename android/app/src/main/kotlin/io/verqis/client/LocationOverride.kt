package io.verqis.client

import android.app.ActivityManager
import android.app.AppOpsManager
import android.content.Context
import android.location.Criteria
import android.location.Location
import android.location.LocationManager
import android.location.provider.ProviderProperties
import android.os.Build
import android.os.Process
import android.os.SystemClock
import android.util.AtomicFile
import androidx.annotation.MainThread
import androidx.core.content.getSystemService
import io.verqis.client.service.LocationPoint
import io.verqis.client.util.Log
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.io.RandomAccessFile
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

private const val TAG = "LocationOverride"

/** Often enough that an app waiting for a fresh fix gets one before it gives up. */
private const val FEED_INTERVAL_MILLIS = 1000L
private const val ACCURACY_METERS = 15f
private const val OWNER_FILE = "location_override_owner"
private const val OWNER_LOCK_FILE = "location_override_owner.lock"

/** Whether the developer settings name this application for mock locations. */
fun mockLocationAllowed(context: Context): Boolean {
    val appOps = context.getSystemService<AppOpsManager>() ?: return false
    val mode = appOps.checkOpNoThrow(AppOpsManager.OPSTR_MOCK_LOCATION, Process.myUid(), context.packageName)
    return mode == AppOpsManager.MODE_ALLOWED
}

/**
 * Called as every process starts, before it could feed anything itself: a process that named
 * itself and is gone left its test providers holding every app at a fix that never moves.
 */
fun releaseLeftoverLocation(context: Context) {
    val providers = TestProviders(context, SystemProviderCalls(context))
    val owner = providers.owner() ?: return
    if (owner != providers.ownProcess() && providers.isAlive(owner)) return
    Log.i(TAG, "Remove the location providers a dead process left")
    providers.release(owner)
}

/** Stands in for the location providers while a session is up. */
class LocationOverride internal constructor(
    private val context: Context,
    private val scope: CoroutineScope,
    calls: ProviderCalls
) {
    constructor(context: Context, scope: CoroutineScope) : this(context, scope, SystemProviderCalls(context))

    private val providers = TestProviders(context, calls)

    /** A feed already under way finishes before the release, or it would add back what the release removed. */
    private val turn = ReentrantLock()

    private var feeding: Job? = null

    var point: LocationPoint? = null

    val feeds: Boolean get() = feeding?.isActive == true

    @MainThread
    fun start() {
        val target = point ?: return
        if (feeding?.isActive == true) return
        if (!mockLocationAllowed(context)) {
            Log.w(TAG, "Not the mock location app; the location stays the device's")
            return
        }
        // Providers fed without a named owner would outlive the process with nobody to remove them.
        if (!providers.claim()) {
            Log.w(TAG, "The location stays the device's: the feeding process is not recorded")
            return
        }
        Log.d(TAG, "Feed the location providers")
        feeding = scope.launch {
            while (isActive && turn.withLock { isActive && providers.feed(target) }) delay(FEED_INTERVAL_MILLIS)
        }
    }

    /** Leaves the providers to a session that took them over from another process. */
    @MainThread
    fun stop() {
        val job = feeding ?: return
        job.cancel()
        feeding = null
        turn.withLock { providers.release(providers.ownProcess()) }
    }
}

/** The system's calls on test providers, apart so a test can hold one: Robolectric has no test providers. */
internal interface ProviderCalls {
    /** Throws [IllegalArgumentException] where there is no test provider [name]. */
    fun locate(name: String, fix: Location)

    fun add(name: String)

    fun remove(name: String)
}

/** The system's test providers, which outlive their process, and the file naming whose they are. */
private class TestProviders(private val context: Context, private val calls: ProviderCalls) {

    private val ownerFile = File(context.noBackupFilesDir, OWNER_FILE)

    private val lockFile = File(context.noBackupFilesDir, OWNER_LOCK_FILE)

    private val names: List<String> = buildList {
        add(LocationManager.GPS_PROVIDER)
        add(LocationManager.NETWORK_PROVIDER)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) add(LocationManager.FUSED_PROVIDER)
    }

    /** A provider gone from under the feed was removed by a session ending in another process. */
    fun feed(target: LocationPoint): Boolean {
        return try {
            for (name in names) {
                val fix = fixAt(name, target)
                try {
                    calls.locate(name, fix)
                } catch (e: IllegalArgumentException) {
                    calls.add(name)
                    calls.locate(name, fix)
                }
            }
            true
        } catch (e: SecurityException) {
            Log.w(TAG, "Mock locations are no longer allowed: ${e.message}")
            false
        } catch (e: IllegalArgumentException) {
            Log.e(TAG, "A location provider refused the fix: ${e.message}")
            false
        } catch (e: IllegalStateException) {
            Log.e(TAG, "The location providers cannot be fed: ${e.message}")
            false
        }
    }

    /**
     * Only while the file still names [owner]: another process may have claimed it since it was read. The owner
     * stays named until every provider is gone, so the next process can try again. Without the lock the name
     * stays too: the file may name a process that claimed it since the read, and only it may remove that name.
     */
    fun release(owner: OwnerProcess) = exclusive { locked ->
        if (owner() != owner) return@exclusive
        var removed = true
        for (name in names) {
            try {
                calls.remove(name)
            } catch (e: IllegalArgumentException) {
                Log.v(TAG, "No test provider $name to remove")
            } catch (e: SecurityException) {
                Log.w(TAG, "Could not remove the test provider $name: ${e.message}")
                removed = false
            }
        }
        if (removed && locked) AtomicFile(ownerFile).delete()
    }

    /** Answers whether the file names this process: written whole or not at all, and only under the lock. */
    fun claim(): Boolean = exclusive { locked ->
        if (!locked) return@exclusive false
        val own = ownProcess()
        val file = AtomicFile(ownerFile)
        val stream = try {
            file.startWrite()
        } catch (e: IOException) {
            Log.w(TAG, "Could not record the feeding process: ${e.message}")
            return@exclusive false
        }
        try {
            stream.write("${own.pid}\n${own.name}".encodeToByteArray())
            file.finishWrite(stream)
            true
        } catch (e: IOException) {
            file.failWrite(stream)
            Log.w(TAG, "Could not record the feeding process: ${e.message}")
            false
        }
    }

    /** Each engine process claims and releases the same file. [action] learns whether it holds the lock. */
    private fun <T> exclusive(action: (locked: Boolean) -> T): T = synchronized(TestProviders::class.java) {
        val channel = try {
            RandomAccessFile(lockFile, "rw").channel
        } catch (e: IOException) {
            Log.w(TAG, "The owner file lock did not open: ${e.message}")
            return action(false)
        }
        channel.use {
            val lock = try {
                it.lock()
            } catch (e: IOException) {
                Log.w(TAG, "The owner file lock was not taken: ${e.message}")
                null
            }
            try {
                action(lock != null)
            } finally {
                lock?.release()
            }
        }
    }

    fun owner(): OwnerProcess? {
        val lines = try {
            AtomicFile(ownerFile).readFully().decodeToString().lines()
        } catch (e: FileNotFoundException) {
            return null
        } catch (e: IOException) {
            Log.w(TAG, "Could not read the feeding process: ${e.message}")
            return null
        }
        val pid = lines.firstOrNull()?.toIntOrNull() ?: return null
        return OwnerProcess(pid, lines.getOrNull(1).orEmpty())
    }

    fun ownProcess(): OwnerProcess {
        val pid = Process.myPid()
        return OwnerProcess(pid, runningProcesses().firstOrNull { it.pid == pid }?.processName.orEmpty())
    }

    fun isAlive(owner: OwnerProcess): Boolean =
        runningProcesses().any { it.pid == owner.pid && it.processName == owner.name }

    private fun runningProcesses() =
        context.getSystemService<ActivityManager>()?.runningAppProcesses.orEmpty()

    private fun fixAt(name: String, target: LocationPoint) = Location(name).apply {
        latitude = target.latitude
        longitude = target.longitude
        accuracy = ACCURACY_METERS
        time = System.currentTimeMillis()
        elapsedRealtimeNanos = SystemClock.elapsedRealtimeNanos()
    }
}

private class SystemProviderCalls(context: Context) : ProviderCalls {

    private val manager = context.getSystemService<LocationManager>()

    override fun locate(name: String, fix: Location) {
        checkNotNull(manager) { "No location manager" }.setTestProviderLocation(name, fix)
    }

    override fun remove(name: String) {
        manager?.removeTestProvider(name)
    }

    override fun add(name: String) {
        val manager = checkNotNull(manager) { "No location manager" }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            manager.addTestProvider(
                name,
                ProviderProperties.Builder()
                    .setHasNetworkRequirement(name == LocationManager.NETWORK_PROVIDER)
                    .setHasSatelliteRequirement(name == LocationManager.GPS_PROVIDER)
                    .setHasAltitudeSupport(true)
                    .setHasSpeedSupport(true)
                    .setHasBearingSupport(true)
                    .setPowerUsage(ProviderProperties.POWER_USAGE_LOW)
                    .setAccuracy(ProviderProperties.ACCURACY_FINE)
                    .build()
            )
        } else {
            // Before 31 this overload takes Criteria's values, the IntDef it carries came with 31.
            @Suppress("DEPRECATION", "WrongConstant")
            manager.addTestProvider(
                name,
                name == LocationManager.NETWORK_PROVIDER,
                name == LocationManager.GPS_PROVIDER,
                false,
                false,
                true,
                true,
                true,
                Criteria.POWER_LOW,
                Criteria.ACCURACY_FINE
            )
        }
        manager.setTestProviderEnabled(name, true)
    }
}

private data class OwnerProcess(val pid: Int, val name: String)
