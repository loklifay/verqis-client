package io.verqis.client.flutter

import android.app.Activity
import android.app.ActivityManager
import android.app.UiModeManager
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.Drawable
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.getSystemService
import androidx.core.graphics.createBitmap
import androidx.core.net.toUri
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.PluginRegistry
import io.verqis.client.AppLocale
import io.verqis.client.CommandShortcut
import io.verqis.client.MenuShortcut
import io.verqis.client.OpenAppShortcut
import io.verqis.client.AutoConnect
import io.verqis.client.AutoConnectStore
import io.verqis.client.StoredReminder
import io.verqis.client.SubscriptionReminders
import io.verqis.client.ConnectionWidgetProvider
import io.verqis.client.ExternalControl
import io.verqis.client.ExternalControlStore
import io.verqis.client.TunnelLeakProbe
import io.verqis.client.WidgetLookStore
import io.verqis.client.flutter.pigeon.AppLanguageMessage
import io.verqis.client.flutter.pigeon.AppTrafficMessage
import io.verqis.client.flutter.pigeon.AppTrafficReadingMessage
import io.verqis.client.flutter.pigeon.SubscriptionReminderMessage
import io.verqis.client.flutter.pigeon.DeviceTraitsMessage
import io.verqis.client.flutter.pigeon.FlutterError
import io.verqis.client.flutter.pigeon.Ikev2CheckMessage
import io.verqis.client.flutter.pigeon.InstalledAppMessage
import io.verqis.client.flutter.pigeon.LocalNetworkAnswerMessage
import io.verqis.client.flutter.pigeon.NetworkNamesAnswerMessage
import io.verqis.client.flutter.pigeon.NightModeMessage
import io.verqis.client.flutter.pigeon.PackageChangesEventChannel
import io.verqis.client.flutter.pigeon.PackageChangesStreamHandler
import io.verqis.client.flutter.pigeon.PowerSavingEventChannel
import io.verqis.client.flutter.pigeon.PowerSavingStreamHandler
import io.verqis.client.flutter.pigeon.ObservedNetworkMessage
import io.verqis.client.flutter.pigeon.ProcessExitMessage
import io.verqis.client.flutter.pigeon.SystemHostApi
import io.verqis.client.flutter.pigeon.UserCheckMessage
import io.verqis.client.flutter.pigeon.TunnelLeakMessage
import io.verqis.client.ikev2.BundleCheck
import io.verqis.client.ikev2.checkBundle
import io.verqis.client.ikev2.readCertificate
import io.verqis.client.ikev2.systemIkev2Available
import io.verqis.client.refreshConnectionWidget
import io.verqis.client.service.TunnelActions
import io.verqis.client.service.createNotificationChannels
import io.verqis.client.util.Log
import io.verqis.client.util.UnderlyingNetwork
import io.verqis.client.util.hasNamePermission
import io.verqis.client.util.namePermission
import io.verqis.client.util.namePermissionRequest
import kotlin.math.roundToInt
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

private const val TAG = "SystemPlugin"

/** Dart tells only «no channel» from «the call failed», so every refusal carries this one code. */
internal const val SYSTEM_UNAVAILABLE = "system_unavailable"

/** The window's request codes, apart from the tunnel channel's. */
internal const val NAMES_REQUEST = 3
internal const val LOCAL_NETWORK_REQUEST = 4
internal const val STORAGE_REQUEST = 5

internal const val LAUNCHER_ALIAS_PREFIX = "Launcher"

/** Not in the SDK's constants until Android 17. */
internal const val ACCESS_LOCAL_NETWORK = "android.permission.ACCESS_LOCAL_NETWORK"
private const val LOCAL_NETWORK_SDK = 37

private const val PROCESS_EXITS = 16
private const val FALLBACK_ICON_DP = 48
private const val PNG_QUALITY = 100

/** A television resolves the document pickers into a stub that only says there is no such app. */
private const val PICKER_STUB_SUFFIX = ".frameworkpackagestubs"

private const val LEAK_ECHO_HOST = "api.ipify.org"
private const val LEAK_ECHO_PORT = 80
private const val LEAK_TIMEOUT_MILLIS = 5_000

/** Launchable first, then by label with unlabelled ones last, then by package, with no case anywhere. */
internal val installedAppOrder: Comparator<InstalledAppMessage> =
    compareByDescending<InstalledAppMessage> { it.launchable }
        .thenBy { it.name == null }
        .thenBy(String.CASE_INSENSITIVE_ORDER) { it.name.orEmpty() }
        .thenBy(String.CASE_INSENSITIVE_ORDER) { it.packageName }

/** Null when the system refused the watch: the plugin answers on without the network beneath a tunnel. */
internal fun watched(network: UnderlyingNetwork, tag: String): UnderlyingNetwork? = try {
    network.apply { bind() }
} catch (e: RuntimeException) {
    Log.e(tag, "The network is not watched: ${e.javaClass.simpleName}")
    null
}

/**
 * Answers about the system and the device, its permissions and settings pages, the launcher icon,
 * the window and the language. Anything that walks the package manager runs off the main thread:
 * on a real device those walks drop frames.
 */
class SystemPlugin(
    /** The engine's, shared with the other plugins that ask after it. */
    private val network: UnderlyingNetwork,
) : FlutterPlugin, ActivityAware, SystemHostApi, PluginRegistry.RequestPermissionsResultListener {

    private var context: Context? = null
    private var underlying: UnderlyingNetwork? = null
    private var packageChanges: PackageChanges? = null
    private var powerSaving: PowerSaving? = null
    private val userCheck = UserCheck()
    private val window = PluginWindow(
        permissions = this,
        results = { requestCode, resultCode, _ -> userCheck.onActivityResult(requestCode, resultCode) }
    )
    /** The permission requests waiting for their answer, by request code. */
    private val asking = mutableMapOf<Int, CompletableDeferred<Unit>>()

    private val launcherIcon = Mutex()
    private val language = Mutex()
    private val nightMode = Mutex()

    /** Dart says each once, and every new window gets them again. */
    private var secureScreen: Boolean? = null
    private var brightScreen: Boolean? = null

    private val appContext: Context
        get() = context ?: throw FlutterError(SYSTEM_UNAVAILABLE, "The channel is detached")

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        // First: most of the channel has nothing to do with the network.
        SystemHostApi.setUp(binding.binaryMessenger, this)
        packageChanges = PackageChanges(binding.applicationContext).also {
            PackageChangesStreamHandler.register(binding.binaryMessenger, it)
        }
        powerSaving = PowerSaving(binding.applicationContext).also {
            PowerSavingStreamHandler.register(binding.binaryMessenger, it)
        }
        underlying = watched(network, TAG)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        SystemHostApi.setUp(binding.binaryMessenger, null)
        PackageChangesEventChannel(binding.binaryMessenger).setStreamHandler(null)
        packageChanges?.stop()
        packageChanges = null
        PowerSavingEventChannel(binding.binaryMessenger).setStreamHandler(null)
        powerSaving?.stop()
        powerSaving = null
        abandonRequests("The app detached from the engine")
        underlying?.unbind()
        underlying = null
        context = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) = takeWindow(binding)

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = takeWindow(binding)

    override fun onDetachedFromActivityForConfigChanges() = window.release()

    override fun onDetachedFromActivity() {
        window.release()
        userCheck.abandon()
        abandonRequests("The window went away")
    }

    private fun takeWindow(binding: ActivityPluginBinding) {
        window.take(binding)
        secureScreen?.let { applySecure(binding.activity, it) }
        brightScreen?.let { applyBright(binding.activity, it) }
    }

    /** A request whose window is gone would keep Dart waiting for ever. */
    private fun abandonRequests(reason: String) {
        asking.values.forEach { it.completeExceptionally(FlutterError(SYSTEM_UNAVAILABLE, reason)) }
        asking.clear()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray): Boolean {
        if (requestCode != NAMES_REQUEST && requestCode != LOCAL_NETWORK_REQUEST && requestCode != STORAGE_REQUEST) {
            return false
        }
        asking[requestCode]?.complete(Unit)
        return true
    }

    override suspend fun deviceTraits(): DeviceTraitsMessage {
        val context = appContext
        return offThePlatformThread(SYSTEM_UNAVAILABLE, TAG) { traitsOf(context) }
    }

    private fun traitsOf(context: Context): DeviceTraitsMessage {
        val packages = context.packageManager
        return DeviceTraitsMessage(
            television = packages.hasSystemFeature(PackageManager.FEATURE_LEANBACK),
            camera = packages.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY),
            opensDocuments = handlesDocuments(packages, Intent.ACTION_OPEN_DOCUMENT),
            createsDocuments = handlesDocuments(packages, Intent.ACTION_CREATE_DOCUMENT),
            ikev2 = systemIkev2Available(context)
        )
    }

    private fun handlesDocuments(packages: PackageManager, action: String): Boolean {
        val intent = Intent(action).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
        return packages.queryIntentActivities(intent, 0).any {
            !it.activityInfo.packageName.endsWith(PICKER_STUB_SUFFIX)
        }
    }

    override suspend fun checkIkev2(bundle: String?, bundlePassword: String, serverCa: String?): Ikev2CheckMessage =
        offThePlatformThread(SYSTEM_UNAVAILABLE, TAG) { ikev2CheckOf(bundle, bundlePassword, serverCa) }

    private fun ikev2CheckOf(bundle: String?, bundlePassword: String, serverCa: String?): Ikev2CheckMessage {
        if (serverCa != null && readCertificate(serverCa) == null) return Ikev2CheckMessage.CA_UNREADABLE
        if (bundle == null) return Ikev2CheckMessage.OK
        return when (checkBundle(bundle, bundlePassword)) {
            BundleCheck.OK -> Ikev2CheckMessage.OK
            BundleCheck.WRONG_PASSWORD -> Ikev2CheckMessage.WRONG_PASSWORD
            BundleCheck.NOT_RSA -> Ikev2CheckMessage.NOT_RSA
            BundleCheck.UNREADABLE -> Ikev2CheckMessage.UNREADABLE
        }
    }

    override suspend fun processExits(sinceMillis: Long): List<ProcessExitMessage> {
        val context = appContext
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return emptyList()
        return offThePlatformThread(SYSTEM_UNAVAILABLE, TAG) {
            val manager = context.getSystemService<ActivityManager>() ?: return@offThePlatformThread emptyList()
            manager.getHistoricalProcessExitReasons(null, 0, PROCESS_EXITS)
                .take(PROCESS_EXITS)
                .filter { it.timestamp >= sinceMillis }
                .map { ProcessExitMessage(it.processName, it.reason.toLong(), it.timestamp) }
        }
    }

    override suspend fun installedApps(): List<InstalledAppMessage> {
        val context = appContext
        return offThePlatformThread(SYSTEM_UNAVAILABLE, TAG) { installedAppsOf(context) }
    }

    override suspend fun installersOf(packages: List<String>): Map<String, String> {
        val manager = appContext.packageManager
        return offThePlatformThread(SYSTEM_UNAVAILABLE, TAG) {
            buildMap { packages.forEach { name -> installerOf(manager, name)?.let { put(name, it) } } }
        }
    }

    private fun installedAppsOf(context: Context): List<InstalledAppMessage> {
        val packages = context.packageManager
        val launchable = launchablePackages(packages)
        return packages.getPackagesHoldingPermissions(arrayOf(android.Manifest.permission.INTERNET), 0)
            .filter { it.packageName != context.packageName }
            .map { installedApp(packages, it, it.packageName in launchable) }
            .sortedWith(installedAppOrder)
    }

    /** What [PackageManager.getLaunchIntentForPackage] would find, asked once for every package. */
    private fun launchablePackages(packages: PackageManager): Set<String> =
        listOf(Intent.CATEGORY_INFO, Intent.CATEGORY_LAUNCHER).flatMapTo(mutableSetOf()) { category ->
            packages.queryIntentActivities(Intent(Intent.ACTION_MAIN).addCategory(category), 0)
                .map { it.activityInfo.packageName }
        }

    private fun installedApp(packages: PackageManager, info: PackageInfo, launchable: Boolean): InstalledAppMessage {
        val application = info.applicationInfo
        val label = application?.loadLabel(packages)?.toString()
        val systemFlags = ApplicationInfo.FLAG_SYSTEM or ApplicationInfo.FLAG_UPDATED_SYSTEM_APP
        return InstalledAppMessage(
            packageName = info.packageName,
            // Dart shows the package name in monospace instead.
            name = label?.takeUnless { it.isBlank() || it == info.packageName },
            hasIcon = application != null && application.icon != 0,
            launchable = launchable,
            system = application != null && application.flags and systemFlags != 0,
            uid = application?.uid?.toLong(),
            firstInstalled = info.firstInstallTime
        )
    }

    override suspend fun browserPackages(): List<String> {
        val context = appContext
        return offThePlatformThread(SYSTEM_UNAVAILABLE, TAG) { browsersOf(context) }
    }

    /** `MATCH_ALL`: without it a verified link handler hides the other browsers of the same link. */
    private fun browsersOf(context: Context): List<String> {
        val packages = context.packageManager
        return listOf("http", "https").flatMapTo(sortedSetOf<String>()) { scheme ->
            val link = Intent(Intent.ACTION_VIEW, "$scheme://example.com/".toUri())
                .addCategory(Intent.CATEGORY_BROWSABLE)
            packages.queryIntentActivities(link, PackageManager.MATCH_ALL).map { it.activityInfo.packageName }
        }.filter { it != context.packageName }
    }

    private fun installerOf(packages: PackageManager, packageName: String): String? = try {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            packages.getInstallSourceInfo(packageName).installingPackageName
        } else {
            @Suppress("DEPRECATION")
            packages.getInstallerPackageName(packageName)
        }
    } catch (e: PackageManager.NameNotFoundException) {
        Log.w(TAG, "No installer: ${e.javaClass.simpleName}")
        null
    } catch (e: IllegalArgumentException) {
        Log.w(TAG, "No installer: ${e.javaClass.simpleName}")
        null
    }

    override suspend fun appIcon(packageName: String, size: Long): ByteArray {
        val context = appContext
        return offThePlatformThread(SYSTEM_UNAVAILABLE, TAG) { iconPng(context, packageName, size.toInt()) }
    }

    private fun iconPng(context: Context, packageName: String, size: Int): ByteArray {
        val packages = context.packageManager
        val icon = try {
            packages.getApplicationIcon(packageName)
        } catch (e: PackageManager.NameNotFoundException) {
            Log.w(TAG, "An icon fell back to the default: ${e.javaClass.simpleName}")
            packages.defaultActivityIcon
        }
        // A colour drawable has no size of its own and says -1.
        val fallback = (FALLBACK_ICON_DP * context.resources.displayMetrics.density).roundToInt()
        val width = sideOf(size, icon.intrinsicWidth, fallback)
        val height = sideOf(size, icon.intrinsicHeight, fallback)
        val bitmap = drawn(icon, width, height)
        return java.io.ByteArrayOutputStream().use { output ->
            bitmap.compress(Bitmap.CompressFormat.PNG, PNG_QUALITY, output)
            output.toByteArray()
        }
    }

    private fun sideOf(requested: Int, intrinsic: Int, fallback: Int): Int = when {
        requested > 0 -> requested
        intrinsic > 0 -> intrinsic
        else -> fallback
    }

    private fun drawn(icon: Drawable, width: Int, height: Int): Bitmap {
        val bitmap = createBitmap(width, height)
        return try {
            icon.setBounds(0, 0, width, height)
            icon.draw(Canvas(bitmap))
            bitmap
        } catch (e: RuntimeException) {
            Log.w(TAG, "An icon did not draw: ${e.javaClass.simpleName}")
            createBitmap(width, height)
        }
    }

    override fun openVpnSettings(): Boolean = open(Intent(Settings.ACTION_VPN_SETTINGS), "The VPN settings")

    override fun openAppSettings(): Boolean = openAppDetails(appContext.packageName)

    override fun openAppDetails(packageName: String): Boolean =
        open(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, packageUri(packageName)), "An app's details")

    override fun requestBatteryExemption(): Boolean {
        val own = packageUri(appContext.packageName)
        @Suppress("BatteryLife")
        val exemption = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, own)
        return open(exemption, "The battery exemption") ||
            open(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS), "The battery optimization list")
    }

    // The app's own page exists from Android 10, before that only the list.
    override fun openUsageAccessSettings(): Boolean =
        open(Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS, packageUri(appContext.packageName)), "The usage access page") ||
            open(Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS), "The usage access list")

    override fun openDeveloperSettings(): Boolean {
        val enabled = Settings.Global.getInt(appContext.contentResolver, Settings.Global.DEVELOPMENT_SETTINGS_ENABLED, 0) != 0
        // The build number there is what unlocks the developer settings.
        val action = if (enabled) Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS else Settings.ACTION_DEVICE_INFO_SETTINGS
        return open(Intent(action), "The developer settings")
    }

    private fun packageUri(packageName: String): Uri = Uri.fromParts("package", packageName, null)

    private fun open(intent: Intent, what: String): Boolean = try {
        appContext.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        true
    } catch (e: RuntimeException) {
        Log.w(TAG, "$what did not open: ${e.javaClass.simpleName}")
        false
    }

    override fun batteryExempt(): Boolean {
        val context = appContext
        val power = context.getSystemService<PowerManager>()
            ?: throw FlutterError(SYSTEM_UNAVAILABLE, "No power manager to ask")
        return power.isIgnoringBatteryOptimizations(context.packageName)
    }

    /** Not `activeNetwork`, which under a tunnel is the tunnel itself. */
    override fun currentNetwork(): ObservedNetworkMessage? {
        val (fingerprint, name, metered) = underlying?.seen() ?: return null
        return ObservedNetworkMessage(
            transport = fingerprint.transport.name.lowercase(),
            subnet = fingerprint.subnet,
            gateway = fingerprint.gateway,
            name = name,
            metered = metered
        )
    }

    override fun networkNamesSupported(): Boolean = io.verqis.client.util.networkNamesSupported()

    override fun networkNamesGranted(): Boolean = hasNamePermission(appContext)

    override suspend fun requestNetworkNames(): NetworkNamesAnswerMessage {
        val context = appContext
        if (hasNamePermission(context)) return NetworkNamesAnswerMessage.GRANTED
        askFor(namePermissionRequest(), NAMES_REQUEST)
        // Asked again rather than read from the result: the system may have shown nothing and answered empty.
        return when {
            hasNamePermission(context) -> NetworkNamesAnswerMessage.GRANTED
            mayAskAgain(namePermission()) -> NetworkNamesAnswerMessage.REFUSED
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU -> NetworkNamesAnswerMessage.NEARBY_DEVICES_BLOCKED
            else -> NetworkNamesAnswerMessage.LOCATION_BLOCKED
        }
    }

    override fun localNetworkGranted(): Boolean {
        val context = appContext
        if (Build.VERSION.SDK_INT < LOCAL_NETWORK_SDK || context.applicationInfo.targetSdkVersion < LOCAL_NETWORK_SDK) return true
        // A permission the system does not know is reported as denied, hence the guard above.
        return ContextCompat.checkSelfPermission(context, ACCESS_LOCAL_NETWORK) == PackageManager.PERMISSION_GRANTED
    }

    override suspend fun requestLocalNetwork(): LocalNetworkAnswerMessage {
        if (localNetworkGranted()) return LocalNetworkAnswerMessage.GRANTED
        askFor(arrayOf(ACCESS_LOCAL_NETWORK), LOCAL_NETWORK_REQUEST)
        return when {
            localNetworkGranted() -> LocalNetworkAnswerMessage.GRANTED
            mayAskAgain(ACCESS_LOCAL_NETWORK) -> LocalNetworkAnswerMessage.REFUSED
            else -> LocalNetworkAnswerMessage.BLOCKED
        }
    }

    override suspend fun saveToDownloads(fileName: String, bytes: ByteArray): String? {
        val context = appContext
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q && !storageGranted(context)) {
            askFor(arrayOf(android.Manifest.permission.WRITE_EXTERNAL_STORAGE), STORAGE_REQUEST)
            if (!storageGranted(context)) return null
        }
        return offThePlatformThread(SYSTEM_UNAVAILABLE, TAG) { saveIntoDownloads(context, fileName, bytes) }
    }

    private fun storageGranted(context: Context): Boolean = ContextCompat.checkSelfPermission(
        context,
        android.Manifest.permission.WRITE_EXTERNAL_STORAGE,
    ) == PackageManager.PERMISSION_GRANTED

    /**
     * Shows the system's question and waits until it is answered or its window goes. The caller
     * reads the outcome from the permission itself.
     */
    private suspend fun askFor(permissions: Array<String>, requestCode: Int) {
        val activity = window.activity ?: throw FlutterError(SYSTEM_UNAVAILABLE, "Asking needs a window")
        if (requestCode in asking) throw FlutterError(SYSTEM_UNAVAILABLE, "Already asking")
        val asked = CompletableDeferred<Unit>()
        asking[requestCode] = asked
        try {
            ActivityCompat.requestPermissions(activity, permissions, requestCode)
            asked.await()
        } finally {
            if (asking[requestCode] === asked) asking.remove(requestCode)
        }
    }

    /** No window counts as «may ask again»: only the settings page is left once it says no. */
    private fun mayAskAgain(permission: String): Boolean {
        val activity = window.activity ?: return true
        return ActivityCompat.shouldShowRequestPermissionRationale(activity, permission)
    }

    override fun setSecureScreen(enabled: Boolean): Boolean {
        secureScreen = enabled
        val activity = window.activity ?: return false
        applySecure(activity, enabled)
        return true
    }

    override fun userCheckSupported(): Boolean = userCheck.supported(appContext)

    override suspend fun checkUser(reason: String): UserCheckMessage {
        val activity = window.activity ?: throw FlutterError(SYSTEM_UNAVAILABLE, "Asking needs a window")
        return userCheck.ask(activity, reason)
    }

    override fun setBrightScreen(enabled: Boolean): Boolean {
        brightScreen = enabled
        val activity = window.activity ?: return false
        applyBright(activity, enabled)
        return true
    }

    private fun applySecure(activity: Activity, enabled: Boolean) {
        if (enabled) {
            activity.window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        } else {
            activity.window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
    }

    /** The window's own setting: the system level stays and comes back when the window goes. */
    private fun applyBright(activity: Activity, enabled: Boolean) {
        val attributes = activity.window.attributes
        attributes.screenBrightness = if (enabled) {
            WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_FULL
        } else {
            WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
        }
        activity.window.attributes = attributes
    }

    override suspend fun setExternalControl(enabled: Boolean, secret: String): Boolean =
        stored { ExternalControlStore.store(ExternalControl(enabled, secret)) }

    override suspend fun setAutoConnect(enabled: Boolean): Boolean =
        stored { AutoConnectStore.store(AutoConnect(enabled)) }

    override suspend fun setSubscriptionReminders(reminders: List<SubscriptionReminderMessage>): List<String>? = stored {
        SubscriptionReminders.store(
            appContext,
            reminders.map {
                StoredReminder(it.key, it.groupId, it.name, it.expireMillis, it.atMillis, it.ended)
            }
        )
    }

    override suspend fun widgetTransparency(): Long = stored { WidgetLookStore.get().transparency.toLong() }

    override suspend fun setWidgetTransparency(percent: Long): Boolean =
        stored { WidgetLookStore.writeTransparency(percent.toInt()) }

    override fun widgetPlaced(): Boolean {
        val held = context ?: return false
        return try {
            val manager = AppWidgetManager.getInstance(held) ?: return false
            manager.getAppWidgetIds(ComponentName(held, ConnectionWidgetProvider::class.java)).isNotEmpty()
        } catch (e: RuntimeException) {
            Log.w(TAG, "Failed to ask for the widgets: ${e.javaClass.simpleName}")
            false
        }
    }

    private suspend fun <T> stored(work: suspend () -> T): T = try {
        work()
    } catch (e: CancellationException) {
        throw e
    } catch (e: FlutterError) {
        throw e
    } catch (e: Exception) {
        Log.e(TAG, "A store failed: ${e.javaClass.simpleName}")
        throw FlutterError(SYSTEM_UNAVAILABLE, e.message)
    }

    override fun appLanguage(): AppLanguageMessage? =
        if (AppLocale.systemKeepsIt) AppLanguageMessage(AppLocale.languageCode(appContext)) else null

    /** In the order asked: the calls start on the main thread in that order and take the lock in it. */
    override suspend fun setAppLanguage(languageCode: String?) {
        val context = appContext
        language.withLock {
            offThePlatformThread(SYSTEM_UNAVAILABLE, TAG) {
                AppLocale.setLanguageCode(context, languageCode)
                if (!AppLocale.systemKeepsIt) MenuShortcut.publish(context)
            }
        }
        // The system's copy arrives as a new configuration, a file tells nobody.
        if (!AppLocale.systemKeepsIt) {
            createNotificationChannels(context)
            context.refreshConnectionWidget()
            context.redrawTunnelNotification()
        }
    }

    /** Dart calls this at every start, so only a difference is written, in the order asked, or two aliases stay on. */
    override suspend fun setLauncherIcon(alias: String) {
        val context = appContext
        launcherIcon.withLock {
            val changed = offThePlatformThread(SYSTEM_UNAVAILABLE, TAG) {
                LauncherAliases(context.packageManager, context.packageName).choose(alias)
                    .also { changed -> if (changed) MenuShortcut.publish(context) }
            }
            if (changed) {
                context.redrawTunnelNotification()
                context.refreshConnectionWidget()
            }
        }
    }

    /** The starting window is themed before Dart runs, from the mode the system keeps for the app. */
    override suspend fun setNightMode(mode: NightModeMessage): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return false
        val context = appContext
        return nightMode.withLock {
            offThePlatformThread(SYSTEM_UNAVAILABLE, TAG) {
                val manager = context.getSystemService<UiModeManager>() ?: return@offThePlatformThread false
                manager.setApplicationNightMode(
                    when (mode) {
                        NightModeMessage.FOLLOW_SYSTEM -> UiModeManager.MODE_NIGHT_AUTO
                        NightModeMessage.LIGHT -> UiModeManager.MODE_NIGHT_NO
                        NightModeMessage.DARK -> UiModeManager.MODE_NIGHT_YES
                    }
                )
                true
            }
        }
    }

    override suspend fun pinIconShortcut(icon: ByteArray, label: String): Boolean {
        val context = appContext
        return offThePlatformThread(SYSTEM_UNAVAILABLE, TAG) { IconShortcut.pin(context, icon, label) }
    }

    override suspend fun pinCommandShortcut(id: String, link: String, label: String): Boolean {
        val context = appContext
        return offThePlatformThread(SYSTEM_UNAVAILABLE, TAG) { CommandShortcut.pin(context, id, link, label) }
    }

    override suspend fun pinOpenAppShortcut(id: String, serverId: String, packageName: String, label: String): Boolean {
        val context = appContext
        return offThePlatformThread(SYSTEM_UNAVAILABLE, TAG) {
            OpenAppShortcut.pin(context, id, serverId, packageName, label)
        }
    }

    override suspend fun renameCommandShortcuts(labels: Map<String, String>): Boolean {
        val context = appContext
        return offThePlatformThread(SYSTEM_UNAVAILABLE, TAG) { CommandShortcut.rename(context, labels) }
    }

    override suspend fun probeTunnelLeak(): TunnelLeakMessage? {
        val context = appContext
        return offThePlatformThread(SYSTEM_UNAVAILABLE, TAG) {
            TunnelLeakProbe.run(context, LEAK_ECHO_HOST, LEAK_ECHO_PORT, LEAK_TIMEOUT_MILLIS)
        }?.let { TunnelLeakMessage(it.exitAddress) }
    }

    override fun mockLocationAllowed(): Boolean = io.verqis.client.mockLocationAllowed(appContext)

    override fun usageAccessGranted(): Boolean = io.verqis.client.usageAccessGranted(appContext)

    override suspend fun appTraffic(startMillis: Long): AppTrafficReadingMessage {
        val context = appContext
        return offThePlatformThread(SYSTEM_UNAVAILABLE, TAG) {
            val reading = io.verqis.client.appTraffic(context, startMillis)
            AppTrafficReadingMessage(
                reading.networkTypes.map(Int::toLong),
                reading.rows.map { AppTrafficMessage(it.uid.toLong(), it.received, it.sent) },
            )
        }
    }
}

/** The service of every engine reads both again from where they live, nothing travels with it. */
private fun Context.redrawTunnelNotification() =
    sendBroadcast(Intent(TunnelActions.REDRAW_NOTIFICATION).setPackage(packageName))

/**
 * The launcher aliases declared in the own manifest. Their full names come from there: a relative
 * name resolves against the Gradle namespace, neither the application id nor the code's package.
 */
internal class LauncherAliases(
    private val packages: PackageManager,
    private val packageName: String
) {
    /** False when the wanted alias was already the only one. */
    fun choose(alias: String): Boolean {
        @Suppress("DEPRECATION")
        val declared = packages.getPackageInfo(
            packageName,
            PackageManager.GET_ACTIVITIES or PackageManager.MATCH_DISABLED_COMPONENTS
        ).activities.orEmpty()
        val candidates = declared
            .filter { it.targetActivity != null && it.name.substringAfterLast('.').startsWith(LAUNCHER_ALIAS_PREFIX) }
            .map { it.name }
        val wanted = candidates.firstOrNull { it.endsWith(".$alias") }
            ?: throw IllegalArgumentException("No launcher alias is named $alias")
        // The window carries no launcher filter of its own, so only aliases resolve here.
        val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).setPackage(packageName)
        val live = packages.queryIntentActivities(launcher, 0).map { it.activityInfo.name }.filter { it in candidates }.toSet()
        val pinned = (live + wanted).filter {
            packages.getComponentEnabledSetting(ComponentName(packageName, it)) != PackageManager.COMPONENT_ENABLED_STATE_DEFAULT
        }.toSet()
        val changes = launcherAliasChanges(wanted, live, pinned)
        // Even an empty write makes every launcher rebuild its list.
        if (changes.isEmpty()) return false
        // Without DONT_KILL_APP the system kills the process that disables its own component.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packages.setComponentEnabledSettings(changes.map { (name, change) ->
                PackageManager.ComponentEnabledSetting(ComponentName(packageName, name), stateOf(change), PackageManager.DONT_KILL_APP)
            })
        } else {
            changes.forEach { (name, change) ->
                packages.setComponentEnabledSetting(ComponentName(packageName, name), stateOf(change), PackageManager.DONT_KILL_APP)
            }
        }
        return true
    }

    private fun stateOf(change: AliasChange): Int = when (change) {
        AliasChange.ENABLE -> PackageManager.COMPONENT_ENABLED_STATE_ENABLED
        AliasChange.RESET -> PackageManager.COMPONENT_ENABLED_STATE_DEFAULT
        AliasChange.DISABLE -> PackageManager.COMPONENT_ENABLED_STATE_DISABLED
    }
}
