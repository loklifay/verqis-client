package io.verqis.client

import android.app.NotificationManager
import android.content.Context
import android.content.pm.ServiceInfo
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf

@RunWith(RobolectricTestRunner::class)
internal class InstallServiceTest {

    private val app get() = RuntimeEnvironment.getApplication()

    @After
    fun end() = InstallService.stop(app)

    private fun started(): InstallService {
        InstallService.show(app, "Installing", "Docker", 1, 3)
        val start = checkNotNull(shadowOf(app).nextStartedService) { "nothing started" }
        val service = Robolectric.buildService(InstallService::class.java, start).create().get()
        service.onStartCommand(start, 0, 1)
        return service
    }

    @Test
    fun `the end of the foreground time stops the service and asks for no foreground again`() {
        val service = started()
        assertNotNull(shadowOf(service).lastForegroundNotification)

        service.onTimeout(1, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)

        assertTrue(shadowOf(service).isStoppedBySelf)
        assertTrue(shadowOf(service).isForegroundStopped)
        assertTrue(InstallService.quotaSpent)
        InstallService.show(app, "Installing", "Docker", 2, 3)
        assertNull(shadowOf(app).nextStartedService)
    }

    @Test
    fun `the end of the foreground time leaves a warning in place of the progress until the operation ends`() {
        val notifications = shadowOf(app.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
        started().onTimeout(1, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)

        val warning = notifications.allNotifications.single()
        assertEquals(app.getString(R.string.installForegroundEnded), shadowOf(warning).contentText)
        assertEquals("Installing", shadowOf(warning).contentTitle)
        assertEquals(0xFFCE5CA9.toInt(), warning.color)

        InstallService.stop(app)

        assertTrue(notifications.allNotifications.isEmpty())
    }

    @Test
    fun `the notification opens the activity behind every launcher alias, so a change of icon leaves it working`() {
        val notifications = shadowOf(app.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
        started().onTimeout(1, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)

        val open = shadowOf(notifications.allNotifications.single().contentIntent).savedIntent

        assertEquals(MainActivity::class.java.name, open.component?.className)
    }

    @Test
    fun `an operation ended after the time ran out leaves the next one free to ask`() {
        started().onTimeout(1, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)

        InstallService.stop(app)

        assertNull(shadowOf(app).nextStartedService)
        assertFalse(InstallService.quotaSpent)
        InstallService.show(app, "Installing", "Docker", 1, 3)
        assertEquals(InstallService::class.java.name, shadowOf(app).nextStartedService?.component?.className)
    }
}
