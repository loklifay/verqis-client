package io.verqis.client.flutter

import android.app.Activity
import android.app.Application
import android.content.Intent
import android.content.pm.PackageInstaller
import io.verqis.client.service.idle
import io.verqis.client.service.waitUntil
import java.io.File
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ActivityController

@RunWith(RobolectricTestRunner::class)
internal class UpdatePluginTest {

    private val app get() = RuntimeEnvironment.getApplication()
    private val installer get() = app.packageManager.packageInstaller
    private var window: ActivityController<Activity>? = null

    @Before
    fun watch() = UpdateConfirmation.watch(app)

    @After
    fun leave() {
        window?.pause()
        idle()
    }

    private fun release(): File = File(app.cacheDir, "release.apk").apply { writeBytes(byteArrayOf(1, 2, 3)) }

    private fun status(id: Int, status: Int, confirmation: Intent? = null) = Intent()
        .putExtra(PackageInstaller.EXTRA_SESSION_ID, id)
        .putExtra(PackageInstaller.EXTRA_STATUS, status)
        .apply { confirmation?.let { putExtra(Intent.EXTRA_INTENT, it) } }

    private fun confirmation() = Intent("android.content.pm.action.CONFIRM_INSTALL")

    private fun opened(): ActivityController<Activity> =
        Robolectric.buildActivity(Activity::class.java).setup().also { window = it }

    @Test
    fun `a commit the system refused abandons its session`() {
        val refused = runCatching { handOver(installer, release()) { throw SecurityException("Refused") } }

        assertTrue(refused.exceptionOrNull() is SecurityException)
        assertTrue(installer.allSessions.isEmpty())
    }

    @Test
    fun `a file that cannot be written abandons its session`() {
        val missing = File(app.cacheDir, "missing.apk")

        val refused = runCatching { handOver(installer, missing) { error("The commit is not reached") } }

        assertTrue(refused.isFailure)
        assertTrue(installer.allSessions.isEmpty())
    }

    @Test
    fun `a confirmation asked while the app is away waits for its window and shows once`() {
        UpdateStatusReceiver().onReceive(app, status(7, PackageInstaller.STATUS_PENDING_USER_ACTION, confirmation()))
        assertNull(shadowOf(app).nextStartedActivity)

        val shown = opened()

        assertEquals(confirmation().action, shadowOf(app).nextStartedActivity?.action)
        shown.pause().resume()
        assertNull(shadowOf(app).nextStartedActivity)
    }

    @Test
    fun `a confirmation a cold process was asked for before the engine attached shows in the first window`() {
        val cold = Application()
        UpdateConfirmation.watch(cold)
        UpdateStatusReceiver().onReceive(app, status(12, PackageInstaller.STATUS_PENDING_USER_ACTION, confirmation()))
        UpdateConfirmation.watch(app)

        val shown = opened()

        assertEquals(confirmation().action, shadowOf(app).nextStartedActivity?.action)
        shown.pause().resume()
        assertNull(shadowOf(app).nextStartedActivity)
    }

    @Test
    fun `a confirmation asked over a window shows at once`() {
        opened()

        UpdateStatusReceiver().onReceive(app, status(8, PackageInstaller.STATUS_PENDING_USER_ACTION, confirmation()))

        assertEquals(confirmation().action, shadowOf(app).nextStartedActivity?.action)
    }

    @Test
    fun `a confirmation the session ended without is not shown later`() {
        UpdateStatusReceiver().onReceive(app, status(9, PackageInstaller.STATUS_PENDING_USER_ACTION, confirmation()))
        UpdateStatusReceiver().onReceive(app, status(9, PackageInstaller.STATUS_FAILURE_ABORTED))

        opened()

        assertNull(shadowOf(app).nextStartedActivity)
    }

    @Test
    fun `a confirmation that cannot open over a window ends the installation`() {
        opened()
        var outcome: String? = null
        UpdateStatusReceiver.await(10) { outcome = it }
        shadowOf(app).checkActivities(true)

        UpdateStatusReceiver().onReceive(app, status(10, PackageInstaller.STATUS_PENDING_USER_ACTION, confirmation()))

        assertEquals("failed", outcome)
    }

    @Test
    fun `a confirmation that cannot open once the app is back ends the installation`() {
        var outcome: String? = null
        UpdateStatusReceiver.await(11) { outcome = it }
        UpdateStatusReceiver().onReceive(app, status(11, PackageInstaller.STATUS_PENDING_USER_ACTION, confirmation()))
        shadowOf(app).checkActivities(true)
        assertNull(outcome)

        opened()

        assertEquals("failed", outcome)
    }

    @Test
    fun `a confirmation asked with nothing to show ends the installation`() {
        opened()
        val id = installer.createSession(PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL))
        var outcome: String? = null
        UpdateStatusReceiver.await(id) { outcome = it }

        UpdateStatusReceiver().onReceive(app, status(id, PackageInstaller.STATUS_PENDING_USER_ACTION))

        assertEquals("failed", outcome)
        assertTrue(installer.allSessions.isEmpty())
    }

    @Test
    fun `an engine that detaches ends the wait for an installation and leaves it to the installer`() {
        val plugin = UpdatePlugin()
        val engine = PluginBindings.of(app, FakeMessenger())
        plugin.onAttachedToEngine(engine)
        val path = release().path
        val install = Call { plugin.install(path) }
        waitUntil("the session to be committed") { installer.allSessions.isNotEmpty() }
        assertFalse(install.done)

        plugin.onDetachedFromEngine(engine)
        waitUntil("the call to end") { install.done }

        assertEquals("install_failed", install.errorCode)
        assertEquals(1, installer.allSessions.size)
    }
}
