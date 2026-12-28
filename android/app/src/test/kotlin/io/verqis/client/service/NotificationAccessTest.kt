package io.verqis.client.service

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

private const val OTHER_CHANNEL = "other"

@RunWith(RobolectricTestRunner::class)
internal class NotificationAccessTest {

    private val app = RuntimeEnvironment.getApplication()
    private val manager: NotificationManager = app.getSystemService(NotificationManager::class.java)

    private fun grant() = shadowOf(app).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)

    private fun channel(id: String, importance: Int) = manager.createNotificationChannel(NotificationChannel(id, id, importance))

    @Test
    fun `from Android 13 nothing is allowed without the permission`() {
        assertFalse(app.notificationsAllowed())
        assertFalse(app.notificationsAllowed(OTHER_CHANNEL))

        grant()

        assertTrue(app.notificationsAllowed())
    }

    @Test
    @Config(sdk = [32])
    fun `below Android 13 there is no permission to miss`() {
        assertTrue(app.notificationsAllowed())
    }

    @Test
    fun `the app's switch forbids every channel`() {
        grant()
        channel(OTHER_CHANNEL, NotificationManager.IMPORTANCE_LOW)
        shadowOf(manager).setNotificationsEnabled(false)

        assertFalse(app.notificationsAllowed())
        assertFalse(app.notificationsAllowed(OTHER_CHANNEL))
    }

    @Test
    fun `a channel set to none forbids itself alone, one not created yet forbids nothing`() {
        grant()
        assertTrue(app.notificationsAllowed(OTHER_CHANNEL))

        channel(REFUSAL_CHANNEL, NotificationManager.IMPORTANCE_NONE)
        channel(OTHER_CHANNEL, NotificationManager.IMPORTANCE_MIN)

        assertFalse(RefusalNotice(app).enabled())
        assertTrue(app.notificationsAllowed(OTHER_CHANNEL))
        assertTrue(app.notificationsAllowed())
    }
}
