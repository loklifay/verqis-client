package io.verqis.client.service

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.os.Build
import androidx.core.content.getSystemService
import io.verqis.client.R
import io.verqis.client.appLaunchIntent
import io.verqis.client.launcherMarkColor
import io.verqis.client.subscriptionChannel
import io.verqis.client.localized
import io.verqis.client.protocol.TunnelState
import io.verqis.client.util.TunnelSpeed
import org.json.JSONObject

const val TUNNEL_NOTIFICATION_ID = 1337

private const val CHANNEL = "io.verqis.client.notifications"
private const val QUIET_CHANNEL = "io.verqis.client.notifications.quiet"
private val FORMER_CHANNELS = listOf(
    "org.amnezia.vpn.notification",
    "org.amnezia.vpn.notifications",
    "org.amnezia.vpn.notifications.quiet"
)

private const val OPEN_REQUEST = 0
private const val CONNECT_REQUEST = 1
private const val DISCONNECT_REQUEST = 2
private const val RECONNECT_REQUEST = 3
private const val NEXT_SERVER_REQUEST = 4
private const val RESUME_REQUEST = 5
private const val CANCEL_WAIT_REQUEST = 6

private const val MINUTE_MILLIS = 60_000L

/** Infinix renders the arrows as emoji. */
private const val CHEVRON_BRAND = "infinix"

/** The words of [state] in the language of the app. «Unknown» reads as «disconnected». */
fun stateLabel(context: Context, state: TunnelState): String = context.localized().labelOf(state)

private fun Context.labelOf(state: TunnelState): String = when (state) {
    TunnelState.DISCONNECTED, TunnelState.UNKNOWN -> getString(R.string.disconnected)
    TunnelState.CONNECTED -> getString(R.string.connected)
    TunnelState.CONNECTING -> getString(R.string.connecting)
    TunnelState.DISCONNECTING -> getString(R.string.disconnecting)
    TunnelState.RECONNECTING -> getString(R.string.reconnecting)
    TunnelState.WAITING -> getString(R.string.waitingForNetwork)
}

fun pauseLeftText(words: Context, leftMillis: Long): String {
    if (leftMillis < MINUTE_MILLIS) return words.getString(R.string.pauseUnderAMinute)
    val minutes = ((leftMillis + MINUTE_MILLIS - 1) / MINUTE_MILLIS).toInt()
    return words.resources.getQuantityString(R.plurals.pauseMinutesLeft, minutes, minutes)
}

/** The system's dialog theme for the consent screen, dark or light as the app's configuration is. */
fun consentDialogTheme(context: Context): Int {
    val night = context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK
    return if (night == Configuration.UI_MODE_NIGHT_YES) {
        android.R.style.Theme_DeviceDefault_Dialog_Alert
    } else {
        android.R.style.Theme_DeviceDefault_Light_Dialog_Alert
    }
}

/**
 * The channels, named in the current language, at every process start and language change:
 * the quiet setting switches under a running service. A channel's importance is the person's.
 */
fun createNotificationChannels(context: Context) {
    val manager = context.getSystemService<NotificationManager>() ?: return
    val words = context.localized()
    val description = words.getString(R.string.notificationChannelDescription)
    val appName = context.applicationInfo.loadLabel(context.packageManager).toString()
    manager.createNotificationChannel(silentChannel(CHANNEL, appName, NotificationManager.IMPORTANCE_DEFAULT, description))
    manager.createNotificationChannel(
        silentChannel(QUIET_CHANNEL, words.getString(R.string.notificationChannelQuietName), NotificationManager.IMPORTANCE_MIN, description)
    )
    manager.createNotificationChannel(refusalChannel(context))
    manager.createNotificationChannel(subscriptionChannel(context))
    FORMER_CHANNELS.forEach(manager::deleteNotificationChannel)
}

private fun silentChannel(id: String, name: String, importance: Int, description: String) =
    NotificationChannel(id, name, importance).apply {
        this.description = description
        setShowBadge(false)
        setSound(null, null)
        enableVibration(false)
        enableLights(false)
    }

/** Which parts the notification carries, as the window wrote them. A missing one is its default. */
data class NotificationParts(
    val speed: Boolean = true,
    val ping: Boolean = true,
    val pingSeconds: Int = PING_SECONDS_LEAST,
    val sessionTime: Boolean = false,
    val serverName: Boolean = true,
    val protocol: Boolean = true,
    val reconnect: Boolean = true,
    val nextServer: Boolean = false,
    /** A Live Update of Android 16: the session's time in a chip of the status bar. */
    val liveUpdate: Boolean = false
) {
    companion object {
        const val CONFIG_KEY = "notificationParts"
        const val PING_SECONDS_LEAST = 5
        const val PING_SECONDS_MOST = 60

        fun of(config: JSONObject): NotificationParts {
            val block = config.optJSONObject(CONFIG_KEY) ?: return NotificationParts()
            val defaults = NotificationParts()
            return NotificationParts(
                speed = block.optBoolean("speed", defaults.speed),
                ping = block.optBoolean("ping", defaults.ping),
                pingSeconds = block.optInt("pingSeconds", defaults.pingSeconds).coerceIn(PING_SECONDS_LEAST, PING_SECONDS_MOST),
                sessionTime = block.optBoolean("sessionTime", defaults.sessionTime),
                serverName = block.optBoolean("serverName", defaults.serverName),
                protocol = block.optBoolean("protocol", defaults.protocol),
                reconnect = block.optBoolean("reconnect", defaults.reconnect),
                nextServer = block.optBoolean("nextServer", defaults.nextServer),
                liveUpdate = block.optBoolean("liveUpdate", defaults.liveUpdate)
            )
        }
    }
}

data class NotificationView(
    val state: TunnelState,
    /** Null without a pause. */
    val pauseLeftMillis: Long?,
    val downByRule: Boolean,
    /** Down while a network's rule hands the session to another process, whose answer decides what comes next. */
    val switching: Boolean = false,
    /** A system tunnel's profile belongs to the system and is not raised again from here. */
    val reconnectable: Boolean = true,
    /** The circle of servers holds one other than the session's. */
    val nextServer: Boolean = false,
    val serverName: String,
    val familyLabel: String,
    val quiet: Boolean,
    val anonymous: Boolean,
    val hiddenOnLockScreen: Boolean,
    val countsBytes: Boolean,
    val speedLine: String?,
    val parts: NotificationParts = NotificationParts(),
    /** Null until the first answer. */
    val pingLine: String? = null,
    /** Wall-clock millis the session came up at, null while it is not up. */
    val connectedAtWall: Long? = null
)

/** The texts of one notification, kept apart from Android's builder so a test can read them. [since] starts a chronometer. */
data class NotificationTexts(
    val title: String,
    val text: String,
    val subText: String?,
    val actions: List<NotificationAction>,
    val since: Long? = null,
    /** Asked of the system as a Live Update. [chip] is the word in its chip, null where the time stands. */
    val promoted: Boolean = false,
    val chip: String? = null
)

enum class NotificationAction { CONNECT, DISCONNECT, RECONNECT, NEXT_SERVER, RESUME, CANCEL_WAIT }

/** [words] is a context already [localized]: before Android 13 each one made reads the language from its file. */
fun notificationTexts(words: Context, view: NotificationView): NotificationTexts {
    val paused = view.pauseLeftMillis
    val title = when {
        paused != null -> words.getString(R.string.paused)
        view.downByRule -> words.getString(R.string.trustedNetwork)
        else -> words.labelOf(view.state)
    }
    val text = when {
        paused != null -> pauseLeftText(words, paused)
        view.downByRule -> words.getString(R.string.trustedNetworkMessage)
        view.state == TunnelState.CONNECTED -> listOfNotNull(
            (view.speedLine ?: speedLine(TunnelSpeed.ZERO)).takeIf { view.parts.speed && view.countsBytes },
            view.pingLine.takeIf { view.parts.ping }
        ).joinToString(" • ")
        else -> ""
    }
    val subText = if (view.anonymous) {
        null
    } else {
        listOfNotNull(
            view.serverName.takeIf { view.parts.serverName },
            view.familyLabel.takeIf { view.parts.protocol }
        ).filter { it.isNotEmpty() }.joinToString(" • ").ifEmpty { null }
    }
    val actions = when {
        view.switching -> emptyList()
        paused != null -> listOf(NotificationAction.RESUME)
        view.state == TunnelState.CONNECTED && !view.downByRule ->
            listOfNotNull(
                NotificationAction.DISCONNECT,
                NotificationAction.RECONNECT.takeIf { view.reconnectable && view.parts.reconnect },
                NotificationAction.NEXT_SERVER.takeIf { view.reconnectable && view.nextServer && view.parts.nextServer }
            )
        view.state == TunnelState.DISCONNECTED || view.downByRule -> listOf(NotificationAction.CONNECT)
        view.state == TunnelState.WAITING -> listOf(NotificationAction.CANCEL_WAIT)
        else -> emptyList()
    }
    val running = paused == null && !view.downByRule
    // A quiet channel is IMPORTANCE_MIN, which the system never promotes.
    val promoted = view.parts.liveUpdate && supportsLiveUpdates() && !view.quiet && running && view.state in PROMOTED_STATES
    val since = view.connectedAtWall.takeIf {
        (view.parts.sessionTime || promoted) && view.state == TunnelState.CONNECTED && running
    }
    val chip = title.takeIf { promoted && view.state != TunnelState.CONNECTED }
    return NotificationTexts(title, text, subText, actions, since, promoted, chip)
}

/** Live Updates are API 36.1: Android 16.0 lacks the setters and throws NoSuchMethodError. */
fun supportsLiveUpdates(): Boolean =
    Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA && Build.VERSION.SDK_INT_FULL >= Build.VERSION_CODES_FULL.BAKLAVA_1

/** A session under way: a Live Update stands for an activity with a start and an end. */
private val PROMOTED_STATES = setOf(TunnelState.CONNECTED, TunnelState.CONNECTING, TunnelState.RECONNECTING, TunnelState.WAITING)

fun speedLine(speed: TunnelSpeed): String {
    val chevrons = Build.BRAND.equals(CHEVRON_BRAND, ignoreCase = true)
    val down = if (chevrons) "˅" else "↓"
    val up = if (chevrons) "˄" else "↑"
    return "$down ${speed.rx.text} • $up ${speed.tx.text}"
}

/** Null millis is a ping nothing answered. */
fun pingLine(context: Context, millis: Long?): String {
    val words = context.localized()
    if (millis == null) return words.getString(R.string.pingSilent)
    val count = millis.coerceIn(0L, Int.MAX_VALUE.toLong()).toInt()
    return words.resources.getQuantityString(R.plurals.pingMillis, count, count)
}

/**
 * The foreground notification of one service. Its time is the moment this was made, or the session's
 * start under a chronometer, because the shade ranks by it and a fresh one every second would lift the row.
 */
class TunnelNotification(private val context: Context) {
    private val createdAt = System.currentTimeMillis()

    /** The launcher's entry and its colour, asked of the package manager again on every redraw but a meter's tick. */
    private var open: PendingIntent? = null
    private var color: Int? = null
    private val actions = mutableMapOf<NotificationAction, PendingIntent>()

    fun enabled(quiet: Boolean): Boolean = context.notificationsAllowed(if (quiet) QUIET_CHANNEL else CHANNEL)

    fun build(
        view: NotificationView,
        words: Context = context.localized(),
        texts: NotificationTexts = notificationTexts(words, view),
        metersOnly: Boolean = false
    ): Notification {
        val builder = Notification.Builder(context, if (view.quiet) QUIET_CHANNEL else CHANNEL)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(texts.title)
            .setContentText(texts.text)
            .setOngoing(true)
            .setShowWhen(texts.since != null)
            .setUsesChronometer(texts.since != null)
            .setWhen(texts.since ?: createdAt)
            .setCategory(Notification.CATEGORY_SERVICE)
            .setVisibility(if (view.hiddenOnLockScreen) Notification.VISIBILITY_SECRET else Notification.VISIBILITY_PUBLIC)
        texts.subText?.let(builder::setSubText)
        @Suppress("DEPRECATION")
        builder.setPriority(if (view.quiet) Notification.PRIORITY_MIN else Notification.PRIORITY_DEFAULT)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        if (texts.promoted && supportsLiveUpdates()) {
            builder.setRequestPromotedOngoing(true)
            texts.chip?.let(builder::setShortCriticalText)
        }
        val launch = if (metersOnly && open != null) open else openIntent().also { open = it }
        launch?.let(builder::setContentIntent)
        color?.let(builder::setColor)
        for (action in texts.actions) {
            val (label, request, name) = when (action) {
                NotificationAction.CONNECT -> Triple(words.getString(R.string.connect), CONNECT_REQUEST, TunnelActions.CONNECT)
                NotificationAction.DISCONNECT -> Triple(words.getString(R.string.disconnect), DISCONNECT_REQUEST, TunnelActions.DISCONNECT)
                NotificationAction.RECONNECT -> Triple(words.getString(R.string.reconnect), RECONNECT_REQUEST, TunnelActions.RECONNECT)
                NotificationAction.NEXT_SERVER -> Triple(words.getString(R.string.nextServer), NEXT_SERVER_REQUEST, TunnelActions.NEXT_SERVER)
                NotificationAction.RESUME -> Triple(words.getString(R.string.widgetResume), RESUME_REQUEST, TunnelActions.RESUME)
                NotificationAction.CANCEL_WAIT -> Triple(words.getString(R.string.cancelWait), CANCEL_WAIT_REQUEST, TunnelActions.CANCEL_WAIT)
            }
            val intent = actions.getOrPut(action) {
                PendingIntent.getBroadcast(
                    context,
                    request,
                    Intent(name).setPackage(context.packageName),
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
                )
            }
            builder.addAction(Notification.Action.Builder(null, label, intent).build())
        }
        return builder.build()
    }

    fun post(notification: Notification) {
        context.getSystemService<NotificationManager>()?.notify(TUNNEL_NOTIFICATION_ID, notification)
    }

    private fun openIntent(): PendingIntent {
        color = context.launcherMarkColor()
        return PendingIntent.getActivity(
            context,
            OPEN_REQUEST,
            context.appLaunchIntent(),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
    }
}
