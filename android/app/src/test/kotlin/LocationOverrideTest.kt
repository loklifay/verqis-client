import android.app.ActivityManager
import android.app.ActivityManager.RunningAppProcessInfo
import android.app.AppOpsManager
import android.content.Context
import android.location.Location
import android.os.Looper
import android.os.Process
import io.verqis.client.LocationOverride
import io.verqis.client.ProviderCalls
import io.verqis.client.releaseLeftoverLocation
import io.verqis.client.service.LocationPoint
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf

/**
 * Robolectric leaves the test providers themselves unimplemented, so these read the file that
 * names the feeding process. What reaches the providers is checked on a device.
 */
@RunWith(RobolectricTestRunner::class)
class LocationOverrideTest {

    private val context: Context = RuntimeEnvironment.getApplication()

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    private val ownerFile = File(context.noBackupFilesDir, "location_override_owner")

    private val xray = "io.verqis.client:verqisXrayService"

    @After
    fun cancelScope() = scope.cancel()

    /** Robolectric allows every operation unless told otherwise, a device refuses this one. */
    private fun chooseForMockLocations(chosen: Boolean = true) {
        shadowOf(context.getSystemService(AppOpsManager::class.java)).setMode(
            AppOpsManager.OPSTR_MOCK_LOCATION,
            Process.myUid(),
            context.packageName,
            if (chosen) AppOpsManager.MODE_ALLOWED else AppOpsManager.MODE_ERRORED
        )
    }

    private fun runningProcesses(vararg processes: Pair<Int, String>) {
        shadowOf(context.getSystemService(ActivityManager::class.java)).setProcesses(
            processes.map { (pid, name) ->
                RunningAppProcessInfo().apply {
                    this.pid = pid
                    processName = name
                }
            }
        )
    }

    private fun started(): LocationOverride {
        val override = LocationOverride(context, scope)
        override.point = LocationPoint(52.5238, 13.3996)
        override.start()
        shadowOf(Looper.getMainLooper()).idle()
        return override
    }

    @Test
    fun `a session names its process while it feeds and forgets it at its end`() {
        chooseForMockLocations()
        val override = started()

        assertTrue(override.feeds)
        assertEquals(Process.myPid().toString(), ownerFile.readLines().first())

        override.stop()

        assertFalse(ownerFile.exists())
    }

    @Test
    fun `a process that could not name itself feeds nothing`() {
        chooseForMockLocations()
        File(context.noBackupFilesDir, "location_override_owner.new").mkdirs()

        val override = started()

        assertFalse(override.feeds)
        assertFalse(ownerFile.exists())
    }

    @Test
    fun `an app not chosen for mock locations does not start`() {
        chooseForMockLocations(chosen = false)
        started()

        assertFalse(ownerFile.exists())
    }

    @Test
    fun `a session with no point does not start`() {
        chooseForMockLocations()
        LocationOverride(context, scope).start()

        assertFalse(ownerFile.exists())
    }

    @Test
    fun `what a dead process left is released when the next one starts`() {
        runningProcesses()
        ownerFile.writeText("4242\n$xray")

        releaseLeftoverLocation(context)

        assertFalse(ownerFile.exists())
    }

    @Test
    fun `what a live process feeds is left to it`() {
        runningProcesses(4242 to xray)
        ownerFile.writeText("4242\n$xray")

        releaseLeftoverLocation(context)

        assertEquals(listOf("4242", xray), ownerFile.readLines())
    }

    @Test
    fun `a process starting under the name of the one that left it releases it`() {
        runningProcesses(Process.myPid() to xray)
        ownerFile.writeText("${Process.myPid()}\n$xray")

        releaseLeftoverLocation(context)

        assertFalse(ownerFile.exists())
    }

    @Test
    fun `a session ending after another took over leaves it in place`() {
        chooseForMockLocations()
        runningProcesses(4242 to xray)
        val override = started()

        ownerFile.writeText("4242\n$xray")
        override.stop()

        assertEquals(listOf("4242", xray), ownerFile.readLines())
    }

    @Test
    fun `a session ending without the lock keeps its name for the cleanup after it`() {
        chooseForMockLocations()
        val override = started()
        val lock = File(context.noBackupFilesDir, "location_override_owner.lock")
        lock.delete()
        lock.mkdirs()

        override.stop()

        assertEquals(Process.myPid().toString(), ownerFile.readLines().first())
        lock.delete()
        runningProcesses()
        releaseLeftoverLocation(context)
        assertFalse(ownerFile.exists())
    }

    @Test
    fun `a process without the lock does not name itself and feeds nothing`() {
        chooseForMockLocations()
        File(context.noBackupFilesDir, "location_override_owner.lock").mkdirs()

        val override = started()

        assertFalse(override.feeds)
        assertFalse(ownerFile.exists())
    }

    /** Providers in memory, [heldAdd] keeps the next add waiting, as a feed inside a system call. */
    private class HeldProviders : ProviderCalls {
        val present: MutableSet<String> = ConcurrentHashMap.newKeySet()
        val heldAdd = CountDownLatch(1)
        val adding = CountDownLatch(1)

        override fun locate(name: String, fix: Location) {
            require(name in present) { "No test provider $name" }
        }

        override fun add(name: String) {
            adding.countDown()
            heldAdd.await(5, TimeUnit.SECONDS)
            present += name
        }

        override fun remove(name: String) {
            present -= name
        }
    }

    @Test
    fun `a feed caught in a call when the session stops adds nothing back after the release`() {
        chooseForMockLocations()
        val providers = HeldProviders()
        val feedScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val override = LocationOverride(context, feedScope, providers)
        override.point = LocationPoint(52.5238, 13.3996)
        override.start()
        assertTrue(providers.adding.await(5, TimeUnit.SECONDS))

        val stopping = Thread { override.stop() }.apply { start() }
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(5)
        while (stopping.state != Thread.State.WAITING && stopping.isAlive) {
            assertTrue("the stop neither waited for the feed nor finished", System.nanoTime() < deadline)
            Thread.sleep(1)
        }
        providers.heldAdd.countDown()
        stopping.join(5_000)

        assertFalse(stopping.isAlive)
        assertEquals(emptySet<String>(), providers.present.toSet())
        assertFalse(ownerFile.exists())
        feedScope.cancel()
    }
}
