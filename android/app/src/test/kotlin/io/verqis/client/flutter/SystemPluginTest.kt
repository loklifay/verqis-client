package io.verqis.client.flutter

import android.Manifest
import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.app.NotificationManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ActivityInfo
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.content.pm.ShortcutManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.NetworkCapabilities
import android.net.Uri
import android.net.wifi.WifiInfo
import android.provider.Settings
import android.view.WindowManager
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.verqis.client.AppLocale
import io.verqis.client.AutoConnectStore
import io.verqis.client.ExternalControlStore
import io.verqis.client.MENU_TOGGLE_ID
import io.verqis.client.MainActivity
import io.verqis.client.flutter.pigeon.FlutterError
import io.verqis.client.flutter.pigeon.Ikev2CheckMessage
import io.verqis.client.flutter.pigeon.LocalNetworkAnswerMessage
import io.verqis.client.flutter.pigeon.NetworkNamesAnswerMessage
import io.verqis.client.localized
import io.verqis.client.service.TunnelActions
import io.verqis.client.service.idle
import io.verqis.client.service.linkProperties
import io.verqis.client.service.waitUntil
import io.verqis.client.util.UnderlyingNetwork
import io.verqis.client.util.namePermission
import java.io.ByteArrayOutputStream
import java.util.Base64
import kotlinx.coroutines.runBlocking
import io.verqis.client.R
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowNetwork
import org.robolectric.util.ReflectionHelpers
import org.robolectric.util.ReflectionHelpers.ClassParameter

private const val SUNSET = "LauncherSunsetOnDark"
private const val OCEAN = "LauncherOceanOnLight"
private const val PACKAGE_CHANNEL = "dev.flutter.pigeon.verqis_client.SystemEventsApi.packageChanges"

@RunWith(RobolectricTestRunner::class)
internal class SystemPluginTest {

    private val app get() = RuntimeEnvironment.getApplication()
    private val packages get() = app.packageManager
    private val plugin by lazy { SystemPlugin(UnderlyingNetwork(app)) }
    private val messenger = FakeMessenger()
    private var engine: FlutterPlugin.FlutterPluginBinding? = null

    @Before
    fun attach() {
        val binding = PluginBindings.of(app, messenger)
        engine = binding
        plugin.onAttachedToEngine(binding)
    }

    @After
    fun detach() {
        engine?.let(plugin::onDetachedFromEngine)
        idle()
    }

    private fun window(): FakeWindow = FakeWindow.create().also { plugin.onAttachedToActivity(it) }

    private fun <T> call(block: suspend SystemPlugin.() -> T): Call<T> = Call { plugin.block() }

    private fun <T> finished(block: suspend SystemPlugin.() -> T): Call<T> = call(block).also { call -> waitUntil("the call") { call.done } }

    private fun component(simpleName: String) = ComponentName(app.packageName, "io.verqis.client.$simpleName")

    /** An alias of the window as the manifest declares it, [enabled] is the manifest's word. */
    private fun alias(simpleName: String, enabled: Boolean) {
        val info = ActivityInfo().apply {
            name = "io.verqis.client.$simpleName"
            packageName = app.packageName
            targetActivity = MainActivity::class.java.name
            this.enabled = enabled
            applicationInfo = app.applicationInfo
        }
        shadowOf(packages).addOrUpdateActivity(info)
        shadowOf(packages).addIntentFilterForActivity(
            component(simpleName),
            android.content.IntentFilter(Intent.ACTION_MAIN).apply { addCategory(Intent.CATEGORY_LAUNCHER) }
        )
    }

    private fun menuOfTheIcon() = checkNotNull(app.getSystemService(ShortcutManager::class.java)).dynamicShortcuts

    private fun stateOf(simpleName: String) = packages.getComponentEnabledSetting(component(simpleName))

    @Test
    fun `the icon already chosen writes nothing`() {
        alias(SUNSET, enabled = true)
        alias(OCEAN, enabled = false)

        finished { setLauncherIcon(SUNSET) }.value

        assertEquals(PackageManager.COMPONENT_ENABLED_STATE_DEFAULT, stateOf(SUNSET))
        assertEquals(PackageManager.COMPONENT_ENABLED_STATE_DEFAULT, stateOf(OCEAN))
        assertTrue(shadowOf(app).broadcastIntents.none { it.action == TunnelActions.REDRAW_NOTIFICATION })
    }

    @Test
    fun `another icon enables its alias and disables the live one without killing the app`() {
        alias(SUNSET, enabled = true)
        alias(OCEAN, enabled = false)

        finished { setLauncherIcon(OCEAN) }.value

        assertEquals(PackageManager.COMPONENT_ENABLED_STATE_ENABLED, stateOf(OCEAN))
        assertEquals(PackageManager.COMPONENT_ENABLED_STATE_DISABLED, stateOf(SUNSET))
        assertEquals(PackageManager.DONT_KILL_APP, shadowOf(packages).getComponentEnabledSettingFlags(component(OCEAN)))
        assertEquals(PackageManager.DONT_KILL_APP, shadowOf(packages).getComponentEnabledSettingFlags(component(SUNSET)))
        assertEquals(TunnelActions.REDRAW_NOTIFICATION, shadowOf(app).broadcastIntents.last().action)
        assertEquals(listOf(MENU_TOGGLE_ID), menuOfTheIcon().map { it.id })
    }

    @Test
    @Config(sdk = [32])
    fun `below Android 13 the icon is changed one alias at a time`() {
        alias(SUNSET, enabled = true)
        alias(OCEAN, enabled = false)

        finished { setLauncherIcon(OCEAN) }.value

        assertEquals(PackageManager.COMPONENT_ENABLED_STATE_ENABLED, stateOf(OCEAN))
        assertEquals(PackageManager.COMPONENT_ENABLED_STATE_DISABLED, stateOf(SUNSET))
    }

    @Test
    fun `two icons chosen in a row leave on only the alias of the last`() {
        alias(SUNSET, enabled = true)
        alias(OCEAN, enabled = false)

        val first = call { setLauncherIcon(OCEAN) }
        val second = call { setLauncherIcon(SUNSET) }
        waitUntil("both calls") { first.done && second.done }

        val enabled = listOf(SUNSET, OCEAN).filter {
            packages.queryIntentActivities(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).setPackage(app.packageName), 0)
                .any { info -> info.activityInfo.name == "io.verqis.client.$it" }
        }
        assertEquals(listOf(SUNSET), enabled)
    }

    @Test
    fun `an unknown icon is refused and nothing is written`() {
        alias(SUNSET, enabled = true)

        val refused = finished { setLauncherIcon("LauncherNope") }

        assertEquals(SYSTEM_UNAVAILABLE, refused.errorCode)
        assertEquals(PackageManager.COMPONENT_ENABLED_STATE_DEFAULT, stateOf(SUNSET))
    }

    private fun png(size: Int): ByteArray = ByteArrayOutputStream().use {
        Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888).compress(Bitmap.CompressFormat.PNG, 100, it)
        it.toByteArray()
    }

    @Test
    fun `the palette shortcut is pinned once and updated after`() {
        val shortcuts = checkNotNull(app.getSystemService(ShortcutManager::class.java))
        shadowOf(shortcuts).setIsRequestPinShortcutSupported(true)

        assertTrue(finished { pinIconShortcut(png(48), "Verqis") }.value)
        val pinned = shortcuts.pinnedShortcuts.single()
        assertEquals(ICON_SHORTCUT_ID, pinned.id)
        assertEquals(ComponentName(app, MainActivity::class.java), pinned.intent?.component)

        assertTrue(finished { pinIconShortcut(png(64), "Verqis") }.value)
        assertEquals(1, shortcuts.pinnedShortcuts.size)
    }

    @Test
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun `a palette shortcut needs a picture and a launcher that pins`() {
        val shortcuts = checkNotNull(app.getSystemService(ShortcutManager::class.java))
        shadowOf(shortcuts).setIsRequestPinShortcutSupported(true)
        assertFalse(finished { pinIconShortcut(byteArrayOf(1, 2, 3), "Verqis") }.value)

        shadowOf(shortcuts).setIsRequestPinShortcutSupported(false)
        assertFalse(finished { pinIconShortcut(png(48), "Verqis") }.value)
    }

    @Test
    @Config(sdk = [34])
    fun `network names refused while the system will still ask`() {
        window()
        val asked = call { requestNetworkNames() }
        assertFalse(asked.done)
        val second = call { requestNetworkNames() }
        assertEquals("a second request while one is open", SYSTEM_UNAVAILABLE, second.errorCode)

        shadowOf(packages).setShouldShowRequestPermissionRationale(namePermission(), true)
        plugin.onRequestPermissionsResult(NAMES_REQUEST, arrayOf(namePermission()), intArrayOf(PackageManager.PERMISSION_DENIED))
        idle()

        assertEquals(NetworkNamesAnswerMessage.REFUSED, asked.value)
    }

    @Test
    @Config(sdk = [34])
    fun `network names refused for good point at the nearby devices permission`() {
        window()
        val asked = call { requestNetworkNames() }

        plugin.onRequestPermissionsResult(NAMES_REQUEST, emptyArray(), IntArray(0))
        idle()

        assertEquals(NetworkNamesAnswerMessage.NEARBY_DEVICES_BLOCKED, asked.value)
    }

    @Test
    @Config(sdk = [32])
    fun `network names refused for good on Android 12 point at location`() {
        window()
        val asked = call { requestNetworkNames() }

        plugin.onRequestPermissionsResult(NAMES_REQUEST, emptyArray(), IntArray(0))
        idle()

        assertEquals(NetworkNamesAnswerMessage.LOCATION_BLOCKED, asked.value)
    }

    @Test
    fun `network names already granted need no dialog`() {
        val window = window()
        shadowOf(app).grantPermissions(namePermission())

        assertEquals(NetworkNamesAnswerMessage.GRANTED, call { requestNetworkNames() }.value)
        assertNull(shadowOf(window.activity).lastRequestedPermission)
    }

    @Test
    fun `a request whose window went for good does not hang`() {
        window()
        val asked = call { requestNetworkNames() }

        plugin.onDetachedFromActivity()
        idle()

        assertEquals(SYSTEM_UNAVAILABLE, asked.errorCode)
    }

    @Test
    fun `network names need a window to ask from`() {
        assertEquals(SYSTEM_UNAVAILABLE, call { requestNetworkNames() }.errorCode)
    }

    @Test
    @Config(sdk = [36])
    fun `the local network is open before Android 17`() {
        assertTrue(plugin.localNetworkGranted())
        assertEquals(LocalNetworkAnswerMessage.GRANTED, call { requestLocalNetwork() }.value)
    }

    @Test
    fun `the local network is open to an app targeting below Android 17`() {
        app.applicationInfo.targetSdkVersion = 36

        assertTrue(plugin.localNetworkGranted())
    }

    @Test
    fun `the local network refused for good is blocked`() {
        window()
        val asked = call { requestLocalNetwork() }
        assertFalse(asked.done)

        val taken = plugin.onRequestPermissionsResult(LOCAL_NETWORK_REQUEST, arrayOf(ACCESS_LOCAL_NETWORK), intArrayOf(PackageManager.PERMISSION_DENIED))
        idle()

        assertTrue(taken)
        assertEquals(LocalNetworkAnswerMessage.BLOCKED, asked.value)
        assertFalse("other codes are left alone", plugin.onRequestPermissionsResult(2, emptyArray(), IntArray(0)))
    }

    @Test
    fun `a secure screen decided before the window reaches it and every recreated one`() {
        assertFalse(plugin.setSecureScreen(true))

        val first = window()
        assertTrue(first.activity.window.attributes.flags and WindowManager.LayoutParams.FLAG_SECURE != 0)

        plugin.onDetachedFromActivityForConfigChanges()
        val recreated = FakeWindow.create()
        plugin.onReattachedToActivityForConfigChanges(recreated)
        assertTrue(recreated.activity.window.attributes.flags and WindowManager.LayoutParams.FLAG_SECURE != 0)
        assertTrue("the old window still has a listener", first.permissionListeners.isEmpty())

        assertTrue(plugin.setSecureScreen(false))
        assertEquals(0, recreated.activity.window.attributes.flags and WindowManager.LayoutParams.FLAG_SECURE)
    }

    @Test
    fun `a bright screen is the window's own brightness`() {
        val window = window()

        assertTrue(plugin.setBrightScreen(true))
        assertEquals(WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_FULL, window.activity.window.attributes.screenBrightness)

        assertTrue(plugin.setBrightScreen(false))
        assertEquals(WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE, window.activity.window.attributes.screenBrightness)
    }

    /** The document pickers resolve into an activity of [packageName]. */
    private fun pickersIn(packageName: String) {
        val picker = ComponentName(packageName, "$packageName.Picker")
        shadowOf(packages).addActivityIfNotPresent(picker)
        listOf(Intent.ACTION_OPEN_DOCUMENT, Intent.ACTION_CREATE_DOCUMENT).forEach { action ->
            shadowOf(packages).addIntentFilterForActivity(picker, android.content.IntentFilter(action).apply {
                addCategory(Intent.CATEGORY_DEFAULT)
                addCategory(Intent.CATEGORY_OPENABLE)
                addDataType("*/*")
            })
        }
    }

    @Test
    fun `a television with stub document pickers has none`() {
        shadowOf(packages).setSystemFeature(PackageManager.FEATURE_LEANBACK, true)
        pickersIn("com.android.frameworkpackagestubs")

        val traits = finished { deviceTraits() }.value

        assertTrue(traits.television)
        assertFalse(traits.opensDocuments)
        assertFalse(traits.createsDocuments)
    }

    @Test
    fun `a phone with a real document picker has one`() {
        pickersIn("com.android.documentsui")

        val traits = finished { deviceTraits() }.value

        assertFalse(traits.television)
        assertTrue(traits.opensDocuments)
        assertTrue(traits.createsDocuments)
    }

    @Test
    @Config(sdk = [28])
    fun `Downloads below Android 10 refused the storage permission saves nothing`() {
        window()
        val asked = call { saveToDownloads("verqis.backup", byteArrayOf(1)) }
        assertFalse(asked.done)

        val taken = plugin.onRequestPermissionsResult(
            STORAGE_REQUEST,
            arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE),
            intArrayOf(PackageManager.PERMISSION_DENIED),
        )
        idle()

        assertTrue(taken)
        assertNull(asked.value)
    }

    @Test
    @Config(sdk = [28])
    fun `Downloads below Android 10 takes a file once the permission is there`() {
        shadowOf(app).grantPermissions(Manifest.permission.WRITE_EXTERNAL_STORAGE)

        val saved = finished { saveToDownloads("verqis.backup", byteArrayOf(1, 2)) }.value

        val folder = android.os.Environment.getExternalStoragePublicDirectory(android.os.Environment.DIRECTORY_DOWNLOADS)
        assertEquals("verqis.backup", saved)
        assertArrayEquals(byteArrayOf(1, 2), java.io.File(folder, "verqis.backup").readBytes())
    }

    private fun exit(process: String, reason: Int, timestamp: Long): ApplicationExitInfo {
        val info = ReflectionHelpers.callConstructor(ApplicationExitInfo::class.java)
        ReflectionHelpers.callInstanceMethod<Any?>(info, "setProcessName", ClassParameter.from(String::class.java, process))
        ReflectionHelpers.callInstanceMethod<Any?>(info, "setReason", ClassParameter.from(Int::class.java, reason))
        ReflectionHelpers.callInstanceMethod<Any?>(info, "setTimestamp", ClassParameter.from(Long::class.java, timestamp))
        return info
    }

    @Test
    @Config(sdk = [28])
    fun `process exits are not kept before Android 11`() {
        assertTrue(finished { processExits(0) }.value.isEmpty())
    }

    @Test
    fun `process exits are the latest sixteen since the moment asked`() {
        val manager = checkNotNull(app.getSystemService(ActivityManager::class.java))
        (1..20).forEach { index ->
            shadowOf(manager).addApplicationExitInfo(exit("${app.packageName}:verqisAwgService", 4, 1_000L * index))
        }

        val exits = finished { processExits(10_000) }.value

        assertTrue(exits.size <= 16)
        assertTrue(exits.isNotEmpty())
        assertTrue(exits.all { it.timestampMillis >= 10_000 })
        assertEquals(4L, exits.first().reason)
        assertEquals("${app.packageName}:verqisAwgService", exits.first().process)
    }

    @Test
    fun `developer settings that are hidden open the device information`() {
        Settings.Global.putInt(app.contentResolver, Settings.Global.DEVELOPMENT_SETTINGS_ENABLED, 0)

        assertTrue(plugin.openDeveloperSettings())

        assertEquals(Settings.ACTION_DEVICE_INFO_SETTINGS, shadowOf(app).nextStartedActivity.action)
    }

    @Test
    fun `developer settings that are shown open themselves`() {
        Settings.Global.putInt(app.contentResolver, Settings.Global.DEVELOPMENT_SETTINGS_ENABLED, 1)

        assertTrue(plugin.openDeveloperSettings())

        assertEquals(Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS, shadowOf(app).nextStartedActivity.action)
    }

    @Test
    fun `a system with no power manager gives no answer about background work`() {
        shadowOf(app).removeSystemService(Context.POWER_SERVICE)

        assertThrows(FlutterError::class.java) { plugin.batteryExempt() }
    }

    @Test
    fun `the battery exemption falls back to the list and says when nothing opened`() {
        shadowOf(app).checkActivities(true)
        assertFalse(plugin.requestBatteryExemption())

        val battery = ComponentName("com.android.settings", "com.android.settings.Battery")
        shadowOf(packages).addActivityIfNotPresent(battery)
        shadowOf(packages).addIntentFilterForActivity(battery, android.content.IntentFilter(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS).apply {
            addCategory(Intent.CATEGORY_DEFAULT)
        })

        assertTrue(plugin.requestBatteryExemption())
        val opened = shadowOf(app).nextStartedActivity
        assertEquals(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS, opened.action)
        assertTrue(opened.flags and Intent.FLAG_ACTIVITY_NEW_TASK != 0)
    }

    @Test
    fun `settings pages open in a task of their own`() {
        assertTrue(plugin.openVpnSettings())
        val vpn = shadowOf(app).nextStartedActivity
        assertEquals(Settings.ACTION_VPN_SETTINGS, vpn.action)
        assertTrue(vpn.flags and Intent.FLAG_ACTIVITY_NEW_TASK != 0)

        assertTrue(plugin.openAppDetails("com.example.other"))
        val details = shadowOf(app).nextStartedActivity
        assertEquals(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, details.action)
        assertEquals("package:com.example.other", details.dataString)
    }

    @Test
    fun `an IKEv2 access is checked as the system would open it`() {
        val bundle = Base64.getEncoder().encodeToString(checkNotNull(javaClass.classLoader?.getResource("ikev2_rsa.p12")).readBytes())

        fun checked(bundle: String?, password: String, serverCa: String?) = finished { checkIkev2(bundle, password, serverCa) }.value

        assertEquals(Ikev2CheckMessage.CA_UNREADABLE, checked(null, "", "!!"))
        assertEquals(Ikev2CheckMessage.CA_UNREADABLE, checked(bundle, "certainly not the password", "!!"))
        assertEquals(Ikev2CheckMessage.OK, checked(null, "", null))
        assertEquals(Ikev2CheckMessage.WRONG_PASSWORD, checked(bundle, "certainly not the password", null))
    }

    @Test
    @Config(sdk = [32])
    fun `the language below Android 13 lives in a file and renames the channels`() {
        assertNull(plugin.appLanguage())

        finished { setAppLanguage("de") }.value

        assertEquals("de", AppLocale.languageCode(app))
        val quiet = checkNotNull(app.getSystemService(NotificationManager::class.java)).getNotificationChannel("io.verqis.client.notifications.quiet")
        assertEquals(app.localized().getString(R.string.notificationChannelQuietName), quiet.name)
        assertEquals("Lautlos", quiet.name)
        assertEquals(listOf("Verbinden oder trennen"), menuOfTheIcon().map { it.shortLabel.toString() })
        assertEquals(TunnelActions.REDRAW_NOTIFICATION, shadowOf(app).broadcastIntents.last().action)
    }

    @Test
    @Config(sdk = [32])
    fun `a language below Android 13 that was not written is a failure for Dart`() {
        java.io.File(app.filesDir, "app_language.new").mkdirs()

        val refused = finished { setAppLanguage("de") }

        assertEquals(SYSTEM_UNAVAILABLE, refused.errorCode)
        assertNull(AppLocale.languageCode(app))
    }

    @Test
    fun `the language from Android 13 is the system's`() {
        assertEquals(null, plugin.appLanguage()?.languageCode)
    }

    @Test
    fun `external control and the widget's look are written to their stores`() {
        assertTrue(finished { setExternalControl(true, "secret") }.value)
        val stored = runBlocking { ExternalControlStore.get() }
        assertTrue(stored.enabled)
        assertEquals("secret", stored.secret)

        assertTrue(finished { setWidgetTransparency(30) }.value)
        assertEquals(30L, finished { widgetTransparency() }.value)
    }

    @Test
    fun `autoconnect is written to its store for the boot receiver`() {
        assertFalse(runBlocking { AutoConnectStore.get() }.enabled)

        assertTrue(finished { setAutoConnect(true) }.value)

        assertTrue(runBlocking { AutoConnectStore.get() }.enabled)
    }

    private fun underlying(capabilities: NetworkCapabilities, link: android.net.LinkProperties) {
        val connectivity = app.connectivity()
        val network = ShadowNetwork.newInstance(7)
        shadowOf(connectivity).setNetworkCapabilities(network, capabilities)
        shadowOf(connectivity).setLinkProperties(network, link)
        shadowOf(connectivity).networkCallbacks.toList().forEach { it.onCapabilitiesChanged(network, capabilities) }
    }

    @Test
    fun `the network under the tunnel names its Wi-Fi`() {
        shadowOf(app).grantPermissions(namePermission())
        val wifi = capabilities(wifi = true)
        val info = WifiInfo.Builder().setSsid("Home".toByteArray()).build()
        ReflectionHelpers.callInstanceMethod<Any?>(wifi, "setTransportInfo", ClassParameter.from(android.net.TransportInfo::class.java, info))
        underlying(wifi, linkProperties(address = "192.168.1.10/24", gateway = "192.168.1.1"))

        val network = checkNotNull(plugin.currentNetwork())

        assertEquals("wifi", network.transport)
        assertEquals("192.168.1.0/24", network.subnet)
        assertEquals("192.168.1.1", network.gateway)
        assertEquals("Home", network.name)
    }

    @Test
    fun `the window's plugins watch the network once and stop with the last`() {
        val shared = UnderlyingNetwork(app)
        val system = SystemPlugin(shared)
        val probe = DpiProbePlugin(shared)
        val binding = PluginBindings.of(app, FakeMessenger())
        fun watching() = shadowOf(app.connectivity()).networkCallbacks.size
        val before = watching()

        system.onAttachedToEngine(binding)
        probe.onAttachedToEngine(binding)
        assertEquals(before + 1, watching())

        system.onDetachedFromEngine(binding)
        assertEquals(before + 1, watching())
        probe.onDetachedFromEngine(binding)
        assertEquals(before, watching())
    }

    @Test
    fun `a cellular network under the tunnel has no subnet`() {
        underlying(capabilities(wifi = false), android.net.LinkProperties())

        val network = checkNotNull(plugin.currentNetwork())

        assertEquals("cellular", network.transport)
        assertNull(network.subnet)
        assertNull(network.gateway)
    }

    private fun packageBroadcast(action: String, packageName: String, replacing: Boolean = false) {
        app.sendBroadcast(Intent(action, Uri.parse("package:$packageName")).putExtra(Intent.EXTRA_REPLACING, replacing))
        idle()
    }

    private fun packagesTold(): List<StreamEvent> = messenger.events(PACKAGE_CHANNEL)

    @Test
    fun `an install, an update and a removal each name their package once`() {
        messenger.listen(PACKAGE_CHANNEL)

        packageBroadcast(Intent.ACTION_PACKAGE_ADDED, "com.example.new")
        packageBroadcast(Intent.ACTION_PACKAGE_REMOVED, "com.example.updated", replacing = true)
        packageBroadcast(Intent.ACTION_PACKAGE_ADDED, "com.example.updated", replacing = true)
        packageBroadcast(Intent.ACTION_PACKAGE_REPLACED, "com.example.updated", replacing = true)
        packageBroadcast(Intent.ACTION_PACKAGE_REMOVED, "com.example.new")

        assertEquals(
            listOf("com.example.new", "com.example.updated", "com.example.new").map(StreamEvent::Value),
            packagesTold()
        )
    }

    @Test
    fun `packages are watched only while Dart listens`() {
        val install = Intent(Intent.ACTION_PACKAGE_ADDED, Uri.parse("package:com.example.new"))
        fun watched() =
            shadowOf(app).registeredReceivers.any { it.intentFilter.match(app.contentResolver, install, false, null) >= 0 }
        assertFalse(watched())

        messenger.listen(PACKAGE_CHANNEL)
        assertTrue(watched())

        messenger.cancel(PACKAGE_CHANNEL)
        assertFalse(watched())
    }
}

@RunWith(RobolectricTestRunner::class)
internal class InstalledAppsTest {

    private val app get() = RuntimeEnvironment.getApplication()
    private val packages get() = app.packageManager
    private val plugin by lazy { SystemPlugin(UnderlyingNetwork(app)) }

    @Before
    fun attach() {
        plugin.onAttachedToEngine(PluginBindings.of(app, FakeMessenger()))
    }

    private fun install(packageName: String, label: String?, launchable: Boolean, flags: Int = 0, uid: Int = 10_100) {
        val application = ApplicationInfo().apply {
            this.packageName = packageName
            nonLocalizedLabel = label
            this.flags = flags
            this.uid = uid
            icon = 1
        }
        shadowOf(packages).installPackage(PackageInfo().apply {
            this.packageName = packageName
            applicationInfo = application
            requestedPermissions = arrayOf(Manifest.permission.INTERNET)
            requestedPermissionsFlags = intArrayOf(PackageInfo.REQUESTED_PERMISSION_GRANTED)
        })
        if (launchable) {
            val activity = ComponentName(packageName, "$packageName.Main")
            shadowOf(packages).addActivityIfNotPresent(activity)
            shadowOf(packages).addIntentFilterForActivity(
                activity,
                android.content.IntentFilter(Intent.ACTION_MAIN).apply { addCategory(Intent.CATEGORY_LAUNCHER) }
            )
        }
    }

    private fun listed() =
        Call { plugin.installedApps() }.also { call -> waitUntil("the list") { call.done } }.value

    @Test
    fun `launchable apps come first, labelled before unlabelled, and the app itself is left out`() {
        install("com.alpha", "Alpha", launchable = false)
        install("com.beta", "beta", launchable = true)
        install("com.alpha2", "Alpha2", launchable = true)
        install("com.z", null, launchable = true)

        val names = listed().filter { it.packageName in setOf("com.alpha", "com.beta", "com.alpha2", "com.z") }

        assertEquals(listOf("com.alpha2", "com.beta", "com.z", "com.alpha"), names.map { it.packageName })
        assertNull(names[2].name)
        assertTrue(listed().none { it.packageName == app.packageName })
    }

    @Test
    fun `equal labels in different case are ordered by package`() {
        install("com.b.mail", "mail", launchable = true)
        install("com.a.mail", "Mail", launchable = true)

        val mail = listed().filter { it.name.equals("mail", ignoreCase = true) }

        assertEquals(listOf("com.a.mail", "com.b.mail"), mail.map { it.packageName })
    }

    @Test
    fun `an update over the firmware is a system app`() {
        install("com.android.chrome", "Chrome", launchable = true, flags = ApplicationInfo.FLAG_UPDATED_SYSTEM_APP, uid = 10_200)

        val chrome = listed().single { it.packageName == "com.android.chrome" }

        assertTrue(chrome.system)
        assertTrue(chrome.launchable)
        assertTrue(chrome.hasIcon)
        assertEquals(10_200L, chrome.uid)
    }

    @Test
    fun `an app opened by its information page counts as launchable`() {
        install("com.example.info", "Info", launchable = false)
        val activity = ComponentName("com.example.info", "com.example.info.Main")
        shadowOf(packages).addActivityIfNotPresent(activity)
        shadowOf(packages).addIntentFilterForActivity(
            activity,
            android.content.IntentFilter(Intent.ACTION_MAIN).apply { addCategory(Intent.CATEGORY_INFO) }
        )

        assertTrue(listed().single { it.packageName == "com.example.info" }.launchable)
    }

    @Test
    fun `the store is told of the packages asked about, and nothing of one without a store or gone`() {
        listOf("ru.example.bank", "ru.example.other", "ru.example.sideloaded").forEach { install(it, it, launchable = true) }
        shadowOf(packages).setInstallSourceInfo("ru.example.bank", "com.android.vending", "com.android.vending")
        shadowOf(packages).setInstallSourceInfo("ru.example.other", "ru.vk.store", "ru.vk.store")

        val stores = Call { plugin.installersOf(listOf("ru.example.bank", "ru.example.sideloaded", "gone.pkg")) }
            .also { call -> waitUntil("the stores") { call.done } }.value

        assertEquals(mapOf("ru.example.bank" to "com.android.vending"), stores)
    }

    @Test
    fun `the icon of a package that is gone is the default one at the size asked`() {
        val png = Call { plugin.appIcon("gone.pkg", 96) }.also { call -> waitUntil("the icon") { call.done } }.value

        val bitmap = checkNotNull(BitmapFactory.decodeByteArray(png, 0, png.size))
        assertEquals(96, bitmap.width)
        assertEquals(96, bitmap.height)
        assertArrayEquals(byteArrayOf(0x89.toByte(), 'P'.code.toByte(), 'N'.code.toByte(), 'G'.code.toByte()), png.copyOf(4))
    }
}
