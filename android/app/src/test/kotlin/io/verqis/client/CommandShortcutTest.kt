package io.verqis.client

import android.content.ComponentName
import android.content.pm.ShortcutManager
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf

internal class CommandShortcutTest {

    @Test
    fun `a tunnel command runs here and a server opens the window`() {
        assertEquals(ShortcutAction.Tunnel(ExternalCommand.CONNECT), shortcutActionOf("verqis://connect"))
        assertEquals(ShortcutAction.Tunnel(ExternalCommand.DISCONNECT), shortcutActionOf("verqis://disconnect"))
        assertEquals(ShortcutAction.Tunnel(ExternalCommand.TOGGLE), shortcutActionOf("verqis://toggle"))
        assertEquals(ShortcutAction.Window("verqis://server/Ab%2Fc"), shortcutActionOf("verqis://server/Ab%2Fc"))
        assertEquals(ShortcutAction.Window("verqis://servers"), shortcutActionOf("verqis://servers"))
    }

    @Test
    fun `anything else on a shortcut is no command`() {
        for (link in listOf(
            null,
            "verqis://reset?sections=rules",
            "verqis://connect/now",
            "verqis://server",
            "verqis://server/",
            "verqis://server/a/b",
            "verqis://servers/a",
            "verqis://state",
            "verqis://open",
            "verqis://open/com.example.office",
            "verqis://open?package=com.example.office&server=a",
            "vpn://connect"
        )) {
            assertNull(link, shortcutActionOf(link))
        }
    }
}

@RunWith(RobolectricTestRunner::class)
internal class CommandShortcutPinTest {

    private val app = RuntimeEnvironment.getApplication()
    private val shortcuts = checkNotNull(app.getSystemService(ShortcutManager::class.java))

    @Test
    fun `a command is pinned once and updated after, beside another one`() {
        shadowOf(shortcuts).setIsRequestPinShortcutSupported(true)

        assertTrue(CommandShortcut.pin(app, "toggle", "verqis://toggle", "Toggle"))
        assertTrue(CommandShortcut.pin(app, "toggle", "verqis://toggle", "Verqis"))
        assertTrue(CommandShortcut.pin(app, "a", "verqis://server/a", "Amsterdam"))

        val pinned = shortcuts.pinnedShortcuts.associateBy { it.id }
        assertEquals(setOf("command.toggle", "command.a"), pinned.keys)
        val toggle = pinned.getValue("command.toggle")
        assertEquals("Verqis", toggle.shortLabel.toString())
        assertEquals("verqis://toggle", toggle.intent?.dataString)
        assertEquals(ComponentName(app, CommandShortcutActivity::class.java), toggle.intent?.component)
    }

    @Test
    fun `a rename reaches the pinned servers it names and nothing else`() {
        shadowOf(shortcuts).setIsRequestPinShortcutSupported(true)
        CommandShortcut.pin(app, "toggle", "verqis://toggle", "Toggle")
        CommandShortcut.pin(app, "server.a", "verqis://server/a", "198.51.100.7")
        CommandShortcut.pin(app, "server.b", "verqis://server/b", "Berlin")

        assertTrue(CommandShortcut.rename(app, mapOf("server.a" to "Verqis server", "server.gone" to "Verqis server")))

        val labels = shortcuts.pinnedShortcuts.associate { it.id to it.shortLabel.toString() }
        assertEquals(
            mapOf("command.toggle" to "Toggle", "command.server.a" to "Verqis server", "command.server.b" to "Berlin"),
            labels
        )
    }

    @Test
    fun `a link with no command and a launcher that cannot pin are refused`() {
        shadowOf(shortcuts).setIsRequestPinShortcutSupported(true)
        assertFalse(CommandShortcut.pin(app, "reset", "verqis://reset", "Reset"))

        shadowOf(shortcuts).setIsRequestPinShortcutSupported(false)
        assertFalse(CommandShortcut.pin(app, "toggle", "verqis://toggle", "Toggle"))
        assertTrue(shortcuts.pinnedShortcuts.isEmpty())
    }
}
