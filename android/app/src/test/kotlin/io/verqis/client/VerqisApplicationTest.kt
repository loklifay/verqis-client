package io.verqis.client

import android.app.NotificationManager
import android.content.ComponentName
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.content.res.Configuration
import android.os.Build
import android.os.LocaleList
import io.verqis.client.flutter.ICON_SHORTCUT_ID
import io.verqis.client.flutter.IconShortcut
import io.verqis.client.service.TunnelServices
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf

@RunWith(RobolectricTestRunner::class)
internal class VerqisApplicationTest {

    private val app get() = RuntimeEnvironment.getApplication()

    private fun configuration(language: String, night: Boolean) = Configuration().apply {
        setLocales(LocaleList.forLanguageTags(language))
        uiMode = if (night) Configuration.UI_MODE_NIGHT_YES else Configuration.UI_MODE_NIGHT_NO
    }

    @Test
    fun `every process is prepared before its components`() {
        assertTrue(app is VerqisApplication)
        assertTrue(TunnelServices.installedDependencies is AppTunnelDependencies)
        val notifications = checkNotNull(app.getSystemService(NotificationManager::class.java))
        assertNotNull(notifications.getNotificationChannel("io.verqis.client.notifications"))
        assertNotNull(notifications.getNotificationChannel("io.verqis.client.notifications.quiet"))
    }

    @Test
    fun `a new language renames the channels and repaints the widget`() {
        val change = configurationChange(
            LocaleList.forLanguageTags("en"),
            Configuration.UI_MODE_NIGHT_NO,
            configuration("ru", night = false),
            Build.VERSION_CODES.VANILLA_ICE_CREAM
        )

        assertTrue(change.renameChannels)
        assertTrue(change.repaintWidget)
    }

    @Test
    fun `a dark theme repaints the widget only where the process picks its colours`() {
        val before12 = configurationChange(
            LocaleList.forLanguageTags("en"),
            Configuration.UI_MODE_NIGHT_NO,
            configuration("en", night = true),
            Build.VERSION_CODES.R
        )
        val from12 = configurationChange(
            LocaleList.forLanguageTags("en"),
            Configuration.UI_MODE_NIGHT_NO,
            configuration("en", night = true),
            Build.VERSION_CODES.S
        )

        assertEquals(ConfigurationChange(renameChannels = false, repaintWidget = true), before12)
        assertEquals(ConfigurationChange(renameChannels = false, repaintWidget = false), from12)
    }
}

@RunWith(RobolectricTestRunner::class)
internal class IconShortcutTest {

    private val app get() = RuntimeEnvironment.getApplication()

    @Test
    fun `a pinned palette shortcut is pointed at the window of this version`() {
        val shortcuts = checkNotNull(app.getSystemService(ShortcutManager::class.java))
        shadowOf(shortcuts).setIsRequestPinShortcutSupported(true)
        val former = Intent(Intent.ACTION_MAIN).setComponent(ComponentName(app.packageName, "io.verqis.client.FormerWindow"))
        shortcuts.requestPinShortcut(ShortcutInfo.Builder(app, ICON_SHORTCUT_ID).setShortLabel("Verqis").setIntent(former).build(), null)

        IconShortcut.retarget(app)

        val pinned = shortcuts.pinnedShortcuts.single()
        assertEquals(ComponentName(app, MainActivity::class.java), pinned.intent?.component)
    }

    @Test
    fun `nothing is retargeted where nothing was pinned`() {
        val shortcuts = checkNotNull(app.getSystemService(ShortcutManager::class.java))

        IconShortcut.retarget(app)

        assertFalse(shortcuts.pinnedShortcuts.any { it.id == ICON_SHORTCUT_ID })
    }
}
