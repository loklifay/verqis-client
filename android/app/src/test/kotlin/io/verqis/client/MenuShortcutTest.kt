package io.verqis.client

import android.content.ComponentName
import android.content.pm.ShortcutManager
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment

import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
internal class MenuShortcutTest {

    private val app = RuntimeEnvironment.getApplication()
    private val shortcuts = checkNotNull(app.getSystemService(ShortcutManager::class.java))

    @Test
    fun `the menu of the icon holds one switch of the tunnel however often it is published`() {
        MenuShortcut.publish(app)
        MenuShortcut.publish(app)

        val toggle = shortcuts.dynamicShortcuts.single()
        assertEquals("Connect or disconnect", toggle.shortLabel.toString())
        assertEquals(ComponentName(app, CommandShortcutActivity::class.java), toggle.intent?.component)
        assertEquals(ShortcutAction.Tunnel(ExternalCommand.TOGGLE), shortcutActionOf(toggle.intent?.dataString))
    }

    @Test
    @Config(sdk = [32])
    fun `the label is in the language of the app and not of the device`() {
        AppLocale.setLanguageCode(app, "de")

        MenuShortcut.publish(app)

        assertEquals("Verbinden oder trennen", shortcuts.dynamicShortcuts.single().shortLabel.toString())
    }

    @Test
    fun `a pinned command keeps its own label beside the menu`() {
        shadowOf(shortcuts).setIsRequestPinShortcutSupported(true)
        assertTrue(CommandShortcut.pin(app, "toggle", TOGGLE_LINK, "Toggle"))

        MenuShortcut.publish(app)

        assertEquals("Toggle", shortcuts.pinnedShortcuts.single().shortLabel.toString())
    }
}
