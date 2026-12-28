package io.verqis.client.service

import android.Manifest
import android.app.KeyguardManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.ComponentName
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.Bundle
import android.os.PowerManager
import io.verqis.client.AppLocale
import io.verqis.client.AwgService
import io.verqis.client.MainActivity
import io.verqis.client.protocol.TunnelState
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** The speed reads `TrafficStats`, which Robolectric does not initialise. */
private const val UNCOUNTED = """{"protocol":"awg","description":"Test","notificationParts":{"speed":false}}"""

@RunWith(RobolectricTestRunner::class)
internal class TunnelNotificationTest : ServiceTest() {

    private val manager: NotificationManager get() = app.getSystemService(NotificationManager::class.java)

    private fun view(
        state: TunnelState = TunnelState.CONNECTED,
        pauseLeftMillis: Long? = null,
        downByRule: Boolean = false,
        anonymous: Boolean = false,
        countsBytes: Boolean = true,
        reconnectable: Boolean = true,
        nextServer: Boolean = false,
        parts: NotificationParts = NotificationParts(),
        pingLine: String? = null,
        connectedAtWall: Long? = null,
        quiet: Boolean = false
    ) = NotificationView(
        state = state,
        pauseLeftMillis = pauseLeftMillis,
        downByRule = downByRule,
        reconnectable = reconnectable,
        nextServer = nextServer,
        serverName = "Server",
        familyLabel = "AmneziaWG",
        quiet = quiet,
        anonymous = anonymous,
        hiddenOnLockScreen = false,
        countsBytes = countsBytes,
        speedLine = null,
        parts = parts,
        pingLine = pingLine,
        connectedAtWall = connectedAtWall
    )

    @Before
    fun allowNotifications() {
        shadowOf(app).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)
    }

    @Test
    fun `a connected session shows its speed, its server, a disconnect and a reconnect`() {
        val texts = notificationTexts(app, view())

        assertEquals("Connected", texts.title)
        assertEquals("↓ 0 B/s • ↑ 0 B/s", texts.text)
        assertEquals("Server • AmneziaWG", texts.subText)
        assertEquals(listOf(NotificationAction.DISCONNECT, NotificationAction.RECONNECT), texts.actions)
    }

    @Test
    fun `the ping follows the speed once it answered`() {
        assertEquals("↓ 0 B/s • ↑ 0 B/s", notificationTexts(app, view()).text)
        assertEquals("↓ 0 B/s • ↑ 0 B/s • 42 ms", notificationTexts(app, view(pingLine = pingLine(app, 42L))).text)
        assertEquals("↓ 0 B/s • ↑ 0 B/s • — ms", notificationTexts(app, view(pingLine = pingLine(app, null))).text)
    }

    @Test
    fun `a part switched off is left out`() {
        val parts = NotificationParts(speed = false, serverName = false, reconnect = false)
        val texts = notificationTexts(app, view(parts = parts, pingLine = "42 ms"))

        assertEquals("42 ms", texts.text)
        assertEquals("AmneziaWG", texts.subText)
        assertEquals(listOf(NotificationAction.DISCONNECT), texts.actions)
        assertEquals("", notificationTexts(app, view(parts = parts.copy(ping = false), pingLine = "42 ms")).text)
        assertNull(notificationTexts(app, view(parts = parts.copy(protocol = false))).subText)
    }

    @Test
    fun `the session's time runs only while it is up`() {
        val parts = NotificationParts(sessionTime = true)

        assertEquals(1_000L, notificationTexts(app, view(parts = parts, connectedAtWall = 1_000L)).since)
        assertNull(notificationTexts(app, view(connectedAtWall = 1_000L)).since)
        assertNull(notificationTexts(app, view(TunnelState.DISCONNECTED, pauseLeftMillis = 59_000L, parts = parts, connectedAtWall = 1_000L)).since)
    }

    @Test
    fun `a Live Update is asked for a session under way, with its time where it is up`() {
        val parts = NotificationParts(liveUpdate = true)

        val up = notificationTexts(app, view(parts = parts, connectedAtWall = 1_000L))
        assertTrue(up.promoted)
        assertEquals(1_000L, up.since)
        assertNull(up.chip)

        val raising = notificationTexts(app, view(TunnelState.CONNECTING, parts = parts))
        assertTrue(raising.promoted)
        assertEquals("Connecting...", raising.chip)
        assertTrue(notificationTexts(app, view(TunnelState.WAITING, parts = parts)).promoted)
    }

    @Test
    fun `no Live Update is asked off, quiet, paused, down by a rule or without a session`() {
        val parts = NotificationParts(liveUpdate = true)

        assertFalse(notificationTexts(app, view()).promoted)
        assertFalse(notificationTexts(app, view(parts = parts, quiet = true)).promoted)
        assertFalse(notificationTexts(app, view(TunnelState.DISCONNECTED, pauseLeftMillis = 59_000L, parts = parts)).promoted)
        assertFalse(notificationTexts(app, view(TunnelState.DISCONNECTED, downByRule = true, parts = parts)).promoted)
        assertFalse(notificationTexts(app, view(TunnelState.DISCONNECTED, parts = parts)).promoted)
        assertFalse(notificationTexts(app, view(TunnelState.DISCONNECTING, parts = parts)).promoted)
    }

    @Test
    @Config(sdk = [36])
    fun `Android 16_0, which has no Live Updates yet, is asked nothing and does not throw`() {
        val built = TunnelNotification(app).build(view(TunnelState.CONNECTING, parts = NotificationParts(liveUpdate = true)))

        assertFalse(built.extras.getBoolean(Notification.EXTRA_REQUEST_PROMOTED_ONGOING))
    }

    @Test
    @Config(sdk = [32, 36])
    fun `without Live Updates the session's time follows its own part alone`() {
        val parts = NotificationParts(liveUpdate = true)

        assertNull(notificationTexts(app, view(parts = parts, connectedAtWall = 1_000L)).since)
        assertEquals(1_000L, notificationTexts(app, view(parts = parts.copy(sessionTime = true), connectedAtWall = 1_000L)).since)
    }

    @Test
    fun `from 36_1 on the notification asks for promotion with the state's word in its chip`() {
        val tunnel = TunnelNotification(app)

        val promoted = tunnel.build(view(TunnelState.CONNECTING, parts = NotificationParts(liveUpdate = true)))
        val plain = tunnel.build(view(TunnelState.CONNECTING))

        assertTrue(promoted.extras.getBoolean(Notification.EXTRA_REQUEST_PROMOTED_ONGOING))
        assertEquals("Connecting...", promoted.shortCriticalText)
        assertFalse(plain.extras.getBoolean(Notification.EXTRA_REQUEST_PROMOTED_ONGOING))
    }

    @Test
    @Config(sdk = [32])
    fun `below Android 16 nothing is asked`() {
        val built = TunnelNotification(app).build(view(TunnelState.CONNECTING, parts = NotificationParts(liveUpdate = true)))

        assertFalse(built.extras.getBoolean(Notification.EXTRA_REQUEST_PROMOTED_ONGOING))
    }

    @Test
    fun `the parts are read from the config, a missing one at its default and the interval within its bounds`() {
        assertEquals(NotificationParts(), NotificationParts.of(JSONObject()))
        val block = JSONObject().put("ping", false).put("pingSeconds", 600).put("sessionTime", true).put("nextServer", true)
            .put("liveUpdate", true)

        assertEquals(
            NotificationParts(ping = false, pingSeconds = 60, sessionTime = true, nextServer = true, liveUpdate = true),
            NotificationParts.of(JSONObject().put(NotificationParts.CONFIG_KEY, block))
        )
        assertEquals(5, NotificationParts.of(JSONObject().put(NotificationParts.CONFIG_KEY, JSONObject().put("pingSeconds", 1))).pingSeconds)
    }

    @Test
    fun `a connected session shows its ping, and a change of the parts reaches it without a reconnect`() {
        screenOn()
        val tunnel = awgService()
        tunnel.connectAndWait(UNCOUNTED)
        waitUntil("the ping") { tunnel.service.postedNotificationTexts?.text == "42 ms" }
        assertEquals(PingRoute.Tunnel, dependencies.pingers.single().route)

        tunnel.send(ServiceAction.RECONFIGURE, Bundle().apply {
            putInt(ChannelKeys.RECONFIGURE_REQUEST, 1)
            putString(ChannelKeys.RECONFIGURE_CONFIG, """{"protocol":"awg","description":"Test","notificationParts":{"speed":false,"ping":false,"sessionTime":true}}""")
        })

        waitUntil("the ping gone") { tunnel.service.postedNotificationTexts?.text == "" }
        assertTrue(dependencies.pingers.single().closed)
        assertTrue(posted().extras.getBoolean(Notification.EXTRA_SHOW_CHRONOMETER))
    }

    private fun Harness<*>.reconfigure(parts: String, server: String = "a") =
        send(ServiceAction.RECONFIGURE, Bundle().apply {
            putInt(ChannelKeys.RECONFIGURE_REQUEST, 1)
            putString(ChannelKeys.RECONFIGURE_CONFIG, metered(parts, server))
        })

    private fun metered(parts: String, server: String = "a") =
        """{"protocol":"awg","description":"Test","sessionServerId":"$server","notificationParts":{"speed":false,"pingSeconds":60$parts}}"""

    @Test
    fun `a change of the look leaves the ping under way, one of its pace or of the server starts it over`() {
        screenOn()
        val tunnel = awgService()
        tunnel.connectAndWait(metered(""))
        waitUntil("the ping") { tunnel.service.postedNotificationTexts?.text == "42 ms" }

        repeat(5) { round ->
            listOf(true, false).forEach { shown ->
                tunnel.reconfigure(",\"sessionTime\":$shown")
                waitUntil("the clock $shown in round $round") { (tunnel.service.postedNotificationTexts?.since != null) == shown }
            }
        }
        settle()
        assertFalse(dependencies.pingers.single().closed)
        assertEquals("42 ms", tunnel.service.postedNotificationTexts?.text)

        tunnel.reconfigure(",\"pingSeconds\":30")
        waitUntil("the new pace") { dependencies.pingers.size == 2 && dependencies.pingers.first().closed }

        tunnel.reconfigure(",\"pingSeconds\":30", server = "b")
        waitUntil("the new server") { dependencies.pingers.size == 3 && dependencies.pingers[1].closed }

        tunnel.disconnect()
        waitUntil("the ping gone") { dependencies.pingers.last().closed }
    }

    private fun lockDevice(locked: Boolean) =
        shadowOf(app.getSystemService(KeyguardManager::class.java)).run {
            setKeyguardLocked(locked)
            setIsDeviceLocked(locked)
        }

    private fun litUnderTheLock(hidden: Boolean): Harness<*> {
        screenOn()
        lockDevice(true)
        val tunnel = awgService()
        tunnel.connectAndWait(JSONObject(UNCOUNTED).put("hiddenOnLockScreen", hidden).toString())
        repeat(3) { app.sendBroadcast(Intent(Intent.ACTION_SCREEN_ON)) }
        settle()
        return tunnel
    }

    @Test
    fun `a notification the lock screen hides is measured once the device is unlocked`() {
        litUnderTheLock(hidden = true)
        assertTrue(dependencies.pingers.isEmpty())

        lockDevice(false)
        repeat(2) { app.sendBroadcast(Intent(Intent.ACTION_USER_PRESENT)) }
        waitUntil("the ping") { dependencies.pingers.isNotEmpty() }
        settle()

        assertEquals(1, dependencies.pingers.size)
    }

    @Test
    fun `a notification the lock screen shows is measured under the lock, and the unlock leaves its ping running`() {
        val tunnel = litUnderTheLock(hidden = false)
        waitUntil("the ping") { tunnel.service.postedNotificationTexts?.text == "42 ms" }
        val measured = dependencies.pingers.size

        lockDevice(false)
        app.sendBroadcast(Intent(Intent.ACTION_USER_PRESENT))
        settle()

        assertEquals(measured, dependencies.pingers.size)
        assertFalse(dependencies.pingers.last().closed)
    }

    @Test
    fun `a screen that goes dark ends the ping still waiting for its answer`() {
        screenOn()
        dependencies.pingsSilent = true
        val tunnel = awgService()
        tunnel.connectAndWait(UNCOUNTED)
        waitUntil("the ping asked") { dependencies.pingers.any { it.sampling } }

        app.sendBroadcast(Intent(Intent.ACTION_SCREEN_OFF))
        waitUntil("the ping ended") { dependencies.pingers.none { it.sampling } }
        app.sendBroadcast(Intent(Intent.ACTION_SCREEN_ON))

        waitUntil("a ping of its own for the lit screen") { dependencies.pingers.last().sampling }
        assertEquals(1, dependencies.pingers.count { it.sampling })
    }

    @Test
    fun `a proxy session is timed through its own port`() {
        screenOn()
        val tunnel = awgService()
        tunnel.connectAndWait("""{"protocol":"awg","description":"Test","notificationParts":{"speed":false},"proxy":{"mode":"loopback","port":2080,"user":"u","password":"p"}}""")

        waitUntil("the ping") { dependencies.pingers.isNotEmpty() }
        assertEquals(PingRoute.Proxy(2080, "u", "p"), dependencies.pingers.single().route)
    }

    @Test
    fun `the change of server is offered where its part is on and the circle holds another server`() {
        val parts = NotificationParts(nextServer = true)

        assertEquals(
            listOf(NotificationAction.DISCONNECT, NotificationAction.RECONNECT, NotificationAction.NEXT_SERVER),
            notificationTexts(app, view(nextServer = true, parts = parts)).actions
        )
        assertEquals(listOf(NotificationAction.DISCONNECT, NotificationAction.RECONNECT), notificationTexts(app, view(parts = parts)).actions)
        assertEquals(listOf(NotificationAction.DISCONNECT, NotificationAction.RECONNECT), notificationTexts(app, view(nextServer = true)).actions)
        assertEquals(listOf(NotificationAction.DISCONNECT), notificationTexts(app, view(nextServer = true, reconnectable = false, parts = parts)).actions)
    }

    @Test
    fun `a system tunnel offers no reconnect`() {
        assertEquals(listOf(NotificationAction.DISCONNECT), notificationTexts(app, view(reconnectable = false)).actions)
    }

    @Test
    fun `a wait for a network offers to end it, and a change under way offers nothing`() {
        assertEquals(listOf(NotificationAction.CANCEL_WAIT), notificationTexts(app, view(TunnelState.WAITING)).actions)
        for (state in listOf(TunnelState.CONNECTING, TunnelState.RECONNECTING, TunnelState.DISCONNECTING)) {
            assertEquals(state.name, emptyList<NotificationAction>(), notificationTexts(app, view(state)).actions)
        }
    }

    @Test
    fun `a session that counts no bytes shows no speed`() {
        assertEquals("", notificationTexts(app, view(countsBytes = false)).text)
    }

    @Test
    fun `a pause counts whole minutes up, then less than a minute`() {
        assertEquals("3 minutes left", notificationTexts(app, view(TunnelState.DISCONNECTED, pauseLeftMillis = 125_000L)).text)
        assertEquals("Less than a minute left", notificationTexts(app, view(TunnelState.DISCONNECTED, pauseLeftMillis = 59_000L)).text)
        assertEquals(listOf(NotificationAction.RESUME), notificationTexts(app, view(TunnelState.DISCONNECTED, pauseLeftMillis = 59_000L)).actions)
    }

    @Test
    fun `a trusted network offers to connect over the rule`() {
        val texts = notificationTexts(app, view(TunnelState.DISCONNECTED, downByRule = true))

        assertEquals("Trusted network", texts.title)
        assertEquals("The tunnel comes back in another network", texts.text)
        assertEquals(listOf(NotificationAction.CONNECT), texts.actions)
    }

    @Test
    fun `a transition offers no action`() {
        assertTrue(notificationTexts(app, view(TunnelState.CONNECTING)).actions.isEmpty())
        assertEquals("Not connected", stateLabel(app, TunnelState.UNKNOWN))
    }

    @Test
    fun `an anonymous session names nothing, in the notification and in the file`() {
        val tunnel = awgService()

        tunnel.connectAndWait("""{"protocol":"awg","description":"Server","anonymousNotification":true}""")

        waitUntil("the notification") { tunnel.service.postedNotificationTexts?.title == "Connected" }
        assertNull(tunnel.service.postedNotificationTexts?.subText)
        waitUntil("the file") { runBlocking { TunnelStateFile.read() }.state == TunnelState.CONNECTED }
        assertTrue(runBlocking { TunnelStateFile.read() }.anonymous)
    }

    @Test
    fun `a quiet session hidden on the lock screen is posted that way, also after a restart without a config`() {
        val quiet = """{"protocol":"awg","description":"Server","quietNotification":true,"hiddenOnLockScreen":true}"""
        dependencies.record.text = quiet
        val tunnel = awgService()

        tunnel.service.onStartCommand(Intent(app, AwgService::class.java), 0, 1)
        idle()

        val notification = checkNotNull(shadowOf(tunnel.service).lastForegroundNotification)
        assertEquals("io.verqis.client.notifications.quiet", notification.channelId)
        assertEquals(Notification.VISIBILITY_SECRET, notification.visibility)
        @Suppress("DEPRECATION")
        assertEquals(Notification.PRIORITY_MIN, notification.priority)
        assertTrue(notification.flags and Notification.FLAG_ONGOING_EVENT != 0)
    }

    @Test
    fun `both channels exist and the former ones are gone`() {
        val former = listOf("org.amnezia.vpn.notification", "org.amnezia.vpn.notifications", "org.amnezia.vpn.notifications.quiet")
        former.forEach { manager.createNotificationChannel(NotificationChannel(it, it, NotificationManager.IMPORTANCE_LOW)) }

        awgService()

        assertEquals("Quiet", manager.getNotificationChannel("io.verqis.client.notifications.quiet")?.name)
        assertEquals(NotificationManager.IMPORTANCE_MIN, manager.getNotificationChannel("io.verqis.client.notifications.quiet")?.importance)
        assertEquals(NotificationManager.IMPORTANCE_DEFAULT, manager.getNotificationChannel("io.verqis.client.notifications")?.importance)
        former.forEach { assertNull(manager.getNotificationChannel(it)) }
    }

    @Test
    fun `the notification's reconnect raises the same session again`() {
        val tunnel = awgService()
        awg.restartFails = false
        tunnel.connectAndWait()

        app.sendBroadcast(Intent(TunnelActions.RECONNECT).setPackage(app.packageName))
        idle()

        waitUntil("raised again") { awg.tunnelRestarts.get() == 1 && tunnel.state == TunnelState.CONNECTED }
        assertEquals(1, awg.starts.get())
    }

    @Test
    fun `a change of language renames the channels and redraws the notification`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        waitUntil("the notification") { tunnel.service.postedNotificationTexts?.title == "Connected" }

        RuntimeEnvironment.setQualifiers("ru")
        tunnel.service.onConfigurationChanged(Configuration(app.resources.configuration))
        idle()

        assertEquals("Тихое", manager.getNotificationChannel("io.verqis.client.notifications.quiet")?.name)
        assertEquals("Подключено", tunnel.service.postedNotificationTexts?.title)
    }

    @Test
    fun `the notification opens the activity behind every launcher alias, so a change of icon leaves it working`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        waitUntil("the notification") { tunnel.service.postedNotificationTexts?.title == "Connected" }

        val open = shadowOf(posted().contentIntent).savedIntent

        assertEquals(MainActivity::class.java.name, open.component?.className)
    }

    @Test
    fun `the notification wears the colour of the launcher's mark and follows a change of it`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        waitUntil("the notification") { tunnel.service.postedNotificationTexts?.title == "Connected" }
        assertEquals(0xFFCE5CA9.toInt(), posted().color)

        switchLauncher(from = "LauncherSunsetOnDark", to = "LauncherOceanOnDark")
        app.sendBroadcast(Intent(TunnelActions.REDRAW_NOTIFICATION).setPackage(app.packageName))
        idle()
        assertEquals(0xFF008DF3.toInt(), posted().color)

        switchLauncher(from = "LauncherOceanOnDark", to = "LauncherSilhouetteOnDark")
        app.sendBroadcast(Intent(TunnelActions.REDRAW_NOTIFICATION).setPackage(app.packageName))
        idle()
        assertEquals(Notification.COLOR_DEFAULT, posted().color)
    }

    @Test
    @Config(sdk = [32])
    fun `the app's language below Android 13 redraws the notification when the app says so`() {
        // ContextCompat guards an unexported receiver with it below 13, Robolectric grants no signature permission.
        shadowOf(app).grantPermissions("${app.packageName}.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION")
        val tunnel = awgService()
        tunnel.connectAndWait()
        waitUntil("the notification") { tunnel.service.postedNotificationTexts?.title == "Connected" }

        AppLocale.setLanguageCode(app, "de")
        app.sendBroadcast(Intent(TunnelActions.REDRAW_NOTIFICATION).setPackage(app.packageName))
        idle()

        assertEquals("Verbunden", tunnel.service.postedNotificationTexts?.title)
    }

    /** Counts the reads of the language, the one thing a notification takes from the files. */
    private class Filed(base: Context, val reads: AtomicInteger = AtomicInteger()) : ContextWrapper(base) {
        override fun getFilesDir() = super.getFilesDir().also { reads.incrementAndGet() }

        override fun createConfigurationContext(overrideConfiguration: Configuration): Context =
            Filed(super.createConfigurationContext(overrideConfiguration), reads)
    }

    private fun languageReads(): Int {
        val context = Filed(app)
        TunnelNotification(context).build(view(nextServer = true, parts = NotificationParts(nextServer = true)))
        return context.reads.get()
    }

    @Test
    @Config(sdk = [32])
    fun `one notification below Android 13 reads the language once and speaks it throughout`() {
        AppLocale.setLanguageCode(app, "de")

        assertEquals(1, languageReads())
        val built = TunnelNotification(app).build(view())
        assertEquals("Verbunden", built.extras.getString(Notification.EXTRA_TITLE))
        assertEquals(listOf("Trennen", "Neu verbinden"), built.actions.map { it.title.toString() })
    }

    @Test
    fun `a notification from Android 13 on reads no language from a file`() {
        assertEquals(0, languageReads())
    }

    private fun screenOn() = shadowOf(app.getSystemService(PowerManager::class.java)).turnScreenOn(true)

    private fun posted(): Notification =
        checkNotNull(shadowOf(manager).getNotification(TUNNEL_NOTIFICATION_ID)) { "nothing posted" }

    private fun switchLauncher(from: String, to: String) {
        fun alias(name: String) = ComponentName(app.packageName, "io.verqis.client.$name")
        app.packageManager.setComponentEnabledSetting(alias(to), PackageManager.COMPONENT_ENABLED_STATE_ENABLED, PackageManager.DONT_KILL_APP)
        app.packageManager.setComponentEnabledSetting(alias(from), PackageManager.COMPONENT_ENABLED_STATE_DISABLED, PackageManager.DONT_KILL_APP)
    }
}
