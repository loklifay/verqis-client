package io.verqis.client

import android.content.ComponentName
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ShortcutManager
import android.os.Looper
import io.verqis.client.protocol.TunnelState
import io.verqis.client.service.TunnelStateFile
import org.junit.After
import org.junit.Before
import org.robolectric.Robolectric
import java.time.Duration
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf

internal class OpenAppDecisionTest {

    @Test
    fun `a down tunnel is raised and a live session of the server is waited for`() {
        assertEquals(OpenAppBefore.START, openAppBefore(TunnelState.DISCONNECTED, null, "a"))
        assertEquals(OpenAppBefore.START, openAppBefore(TunnelState.UNKNOWN, "b", "a"))
        for (state in listOf(TunnelState.CONNECTING, TunnelState.CONNECTED, TunnelState.RECONNECTING, TunnelState.WAITING)) {
            assertEquals(OpenAppBefore.WAIT, openAppBefore(state, "a", "a"))
        }
    }

    @Test
    fun `a session of another server is never switched`() {
        for (state in listOf(TunnelState.CONNECTING, TunnelState.CONNECTED, TunnelState.RECONNECTING, TunnelState.WAITING)) {
            assertEquals(OpenAppBefore.ANOTHER_SERVER, openAppBefore(state, "b", "a"))
            assertEquals(OpenAppBefore.ANOTHER_SERVER, openAppBefore(state, null, "a"))
            assertEquals(OpenAppWhile.ANOTHER_SERVER, openAppWhile(state, "b", "a"))
        }
    }

    @Test
    fun `a tunnel going down is not raised over`() {
        assertEquals(OpenAppBefore.BUSY, openAppBefore(TunnelState.DISCONNECTING, "a", "a"))
    }

    @Test
    fun `only a connected session of the server opens the app`() {
        assertEquals(OpenAppWhile.OPEN, openAppWhile(TunnelState.CONNECTED, "a", "a"))
        for (state in listOf(TunnelState.CONNECTING, TunnelState.RECONNECTING, TunnelState.WAITING)) {
            assertEquals(OpenAppWhile.WAIT, openAppWhile(state, "a", "a"))
        }
        for (state in listOf(TunnelState.DISCONNECTED, TunnelState.DISCONNECTING, TunnelState.UNKNOWN)) {
            assertEquals(OpenAppWhile.FAILED, openAppWhile(state, "a", "a"))
        }
    }
}

/** The launcher entry the package manager answers [getLaunchIntentForPackage] from. */
private fun launchable(packageName: String) {
    val entry = ComponentName(packageName, "$packageName.Main")
    val packages = shadowOf(RuntimeEnvironment.getApplication().packageManager)
    packages.addActivityIfNotPresent(entry)
    packages.addIntentFilterForActivity(
        entry,
        IntentFilter(Intent.ACTION_MAIN).apply { addCategory(Intent.CATEGORY_LAUNCHER) }
    )
}

@RunWith(RobolectricTestRunner::class)
internal class OpenAppShortcutPinTest {

    private val app = RuntimeEnvironment.getApplication()
    private val shortcuts = checkNotNull(app.getSystemService(ShortcutManager::class.java))

    @Test
    fun `an application is pinned with its server and no link`() {
        shadowOf(shortcuts).setIsRequestPinShortcutSupported(true)
        launchable(app.packageName)

        assertTrue(OpenAppShortcut.pin(app, "a.${app.packageName}", "a", app.packageName, "Office"))

        val pinned = shortcuts.pinnedShortcuts.single()
        assertEquals("open.a.${app.packageName}", pinned.id)
        assertEquals("Office", pinned.shortLabel.toString())
        val intent = checkNotNull(pinned.intent)
        assertNull(intent.data)
        assertEquals(ACTION_OPEN_APP_SHORTCUT, intent.action)
        assertEquals(ComponentName(app, CommandShortcutActivity::class.java), intent.component)
        assertTrue(OpenAppShortcut.isOpenIntent(intent))
        assertNull(shortcutActionOf(intent.dataString))
    }

    @Test
    fun `an application the launcher does not have or a launcher that cannot pin are refused`() {
        shadowOf(shortcuts).setIsRequestPinShortcutSupported(true)
        launchable(app.packageName)
        assertFalse(OpenAppShortcut.pin(app, "a.gone", "a", "com.example.gone", "Gone"))
        assertFalse(OpenAppShortcut.pin(app, "a.empty", "", app.packageName, "Empty"))

        shadowOf(shortcuts).setIsRequestPinShortcutSupported(false)
        assertFalse(OpenAppShortcut.pin(app, "a.x", "a", app.packageName, "Office"))
        assertTrue(shortcuts.pinnedShortcuts.isEmpty())
    }

    @Test
    fun `no other intent is taken for the shortcut`() {
        assertFalse(OpenAppShortcut.isOpenIntent(null))
        assertFalse(OpenAppShortcut.isOpenIntent(Intent(ACTION_COMMAND_SHORTCUT)))
    }
}

@RunWith(RobolectricTestRunner::class)
internal class OpenAppShortcutActivityTest {

    private val app = RuntimeEnvironment.getApplication()
    private var state = TunnelState.CONNECTING

    @Before
    fun readTheSessionFromHere() {
        OpenAppShortcut.readSession = { state to "a" }
        launchable(OFFICE)
    }

    @After
    fun readTheStateFile() {
        OpenAppShortcut.readSession = { context ->
            val document = TunnelStateFile.read()
            context.settledStateOf(document) to document.serverId
        }
    }

    private fun press() = Intent(ACTION_OPEN_APP_SHORTCUT)
        .setComponent(ComponentName(app, CommandShortcutActivity::class.java))
        .putExtra("io.verqis.client.extra.server_id", "a")
        .putExtra("io.verqis.client.extra.package", OFFICE)

    private fun waitFor(seconds: Long) = shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(seconds))

    @Test
    fun `a session confirmed while the screen is on opens the application`() {
        val controller = Robolectric.buildActivity(CommandShortcutActivity::class.java, press()).setup()
        waitFor(2)
        assertNull(shadowOf(app).nextStartedActivity)

        state = TunnelState.CONNECTED
        waitFor(2)

        assertEquals(OFFICE, shadowOf(app).nextStartedActivity?.`package`)
        controller.destroy()
    }

    @Test
    fun `a session confirmed after the screen was left opens nothing`() {
        val controller = Robolectric.buildActivity(CommandShortcutActivity::class.java, press()).setup()
        waitFor(2)

        controller.pause().stop()
        state = TunnelState.CONNECTED
        waitFor(5)

        assertNull(shadowOf(app).nextStartedActivity)
        controller.destroy()
    }

    private companion object {
        const val OFFICE = "com.example.office"
    }
}
