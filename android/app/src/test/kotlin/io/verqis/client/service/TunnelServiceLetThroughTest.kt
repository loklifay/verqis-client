package io.verqis.client.service

import android.Manifest
import android.app.NotificationManager
import android.os.Bundle
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf

private const val GAME = "com.example.game"
private const val NOTIFYING = """{"protocol":"awg","description":"Test","blockedAppsNotify":true}"""

@RunWith(RobolectricTestRunner::class)
internal class TunnelServiceLetThroughTest : ServiceTest() {

    private val manager: NotificationManager get() = app.getSystemService(NotificationManager::class.java)

    private fun notices() = manager.activeNotifications.filter { it.notification.channelId == REFUSAL_CHANNEL }

    private fun Harness<*>.untaken(): Map<String, Long> {
        val entries = statuses().last().getBundle(ChannelKeys.APPS_LET_THROUGH) ?: Bundle()
        return entries.keySet().associateWith { entries.getLong(it) }
    }

    @Before
    fun allowNotifications() {
        shadowOf(app).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)
    }

    @Test
    fun `the first refusal of a blocked app is a notice whose button lets it through until the client takes it`() {
        val tunnel = awgService()
        tunnel.connectAndWait(NOTIFYING)

        awg.inputs.blockedAppRefused(GAME)
        idle()
        val notice = notices().single()
        assertEquals(GAME, notice.tag)

        notice.notification.actions.single().actionIntent.send()
        idle()
        val until = awg.inputs.appsLetThrough.getValue(GAME)
        assertTrue(until > System.currentTimeMillis())
        assertEquals(mapOf(GAME to until), tunnel.untaken())

        tunnel.send(ServiceAction.FORGET_APPS_LET_THROUGH, Bundle().apply {
            putBundle(ChannelKeys.APPS_LET_THROUGH, Bundle().apply { putLong(GAME, until) })
        })
        idle()
        assertTrue(tunnel.untaken().isEmpty())
        assertEquals(mapOf(GAME to until), awg.inputs.appsLetThrough)

        tunnel.send(ServiceAction.RECONFIGURE, Bundle().apply {
            putInt(ChannelKeys.RECONFIGURE_REQUEST, 1)
            putString(ChannelKeys.RECONFIGURE_CONFIG, NOTIFYING)
        })
        waitUntil("the change taken") { tunnel.events(ServiceEvent.RECONFIGURED).isNotEmpty() }
        assertTrue(awg.inputs.appsLetThrough.isEmpty())
    }

    @Test
    fun `a session that did not ask for notices posts none`() {
        val tunnel = awgService()
        tunnel.connectAndWait()

        awg.inputs.blockedAppRefused(GAME)
        idle()

        assertTrue(notices().isEmpty())
    }
}
