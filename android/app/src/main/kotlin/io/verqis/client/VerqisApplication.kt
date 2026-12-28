package io.verqis.client

import android.app.Application
import android.content.res.Configuration
import android.os.Build
import android.os.LocaleList
import io.verqis.client.service.TunnelServices
import io.verqis.client.service.TunnelStateFile
import io.verqis.client.service.createNotificationChannels
import io.verqis.client.util.Log
import io.verqis.client.util.Prefs

/** Runs in every process of the package, before any of its components. */
class VerqisApplication : Application() {

    private var locales: LocaleList = LocaleList.getEmptyLocaleList()
    private var nightMode = 0

    override fun onCreate() {
        super.onCreate()
        // The log reads its saving choice from the settings as it opens.
        Prefs.init(this)
        Log.init(this)
        TunnelStateFile.init(this)
        ExternalControlStore.init(this)
        AutoConnectStore.init(this)
        WidgetLookStore.init(this)
        SubscriptionReminders.init(this)
        TunnelServices.install(AppTunnelDependencies(this))
        releaseLeftoverLocation(this)
        remember(resources.configuration)
        createNotificationChannels(this)
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        val change = configurationChange(locales, nightMode, newConfig, Build.VERSION.SDK_INT)
        remember(newConfig)
        // From the configuration, not the locale manager: on Android 16 it still answers the old language here.
        if (change.renameChannels) {
            createNotificationChannels(this)
            MenuShortcut.publish(this)
        }
        if (change.repaintWidget) refreshConnectionWidget()
    }

    private fun remember(configuration: Configuration) {
        locales = configuration.locales
        nightMode = configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK
    }
}

internal data class ConfigurationChange(val renameChannels: Boolean, val repaintWidget: Boolean)

/** From Android 12 the launcher picks the widget dot's colour itself, before that this process resolves it. */
internal fun configurationChange(
    locales: LocaleList,
    nightMode: Int,
    next: Configuration,
    sdk: Int
): ConfigurationChange {
    val languageChanged = next.locales != locales
    val nightChanged = (next.uiMode and Configuration.UI_MODE_NIGHT_MASK) != nightMode
    val nightMatters = nightChanged && sdk < Build.VERSION_CODES.S
    return ConfigurationChange(
        renameChannels = languageChanged,
        repaintWidget = languageChanged || nightMatters
    )
}
