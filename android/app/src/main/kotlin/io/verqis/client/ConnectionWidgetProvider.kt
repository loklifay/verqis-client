package io.verqis.client

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.util.SizeF
import android.view.View
import android.widget.RemoteViews
import androidx.core.content.ContextCompat
import androidx.core.net.toUri
import io.verqis.client.protocol.TunnelState
import io.verqis.client.service.TunnelActions
import io.verqis.client.service.TunnelExtras
import io.verqis.client.service.TunnelFamily
import io.verqis.client.service.TunnelStateDocument
import io.verqis.client.service.TunnelStateFile
import io.verqis.client.service.WidgetServer
import io.verqis.client.service.stateLabel
import io.verqis.client.util.Log
import io.verqis.client.util.Unexpected
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

private const val TAG = "ConnectionWidgetProvider"

const val ACTION_WIDGET_TOGGLE = "io.verqis.client.action.widget.toggle"
const val ACTION_WIDGET_SECOND = "io.verqis.client.action.widget.second"
const val ACTION_WIDGET_SERVER = "io.verqis.client.action.widget.server"

private const val EXTRA_SERVER_ID = "serverId"

private const val TOGGLE_REQUEST_CODE = 0
private const val OPEN_REQUEST_CODE = 1
private const val SECOND_REQUEST_CODE = 2
private const val SERVER_REQUEST_CODE = 3
private const val SERVERS_REQUEST_CODE = 4

/** Outlives the receiver and the configure screen, either of which may end before a write. */
internal val widgetScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

/** One pass at a time between suspensions, not to the end of one. [publishLatest] orders them all. */
private val painting = Dispatchers.IO.limitedParallelism(1)

private const val REPUBLISHES = 3

/**
 * Reads [TunnelStateFile], as the tile does: while the service is down there is nothing to bind to.
 * A press needing VPN consent is an activity, since a broadcast would be a refused background start.
 */
class ConnectionWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        context.paintConnectionWidgets(appWidgetManager, appWidgetIds)
    }

    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle
    ) {
        super.onAppWidgetOptionsChanged(context, appWidgetManager, appWidgetId, newOptions)
        context.paintConnectionWidgets(appWidgetManager, intArrayOf(appWidgetId), newOptions)
    }

    override fun onDeleted(context: Context, appWidgetIds: IntArray) {
        val pending = goAsync()
        widgetScope.launch {
            try {
                WidgetLookStore.forget(appWidgetIds)
            } finally {
                pending.finish()
            }
        }
    }

    override fun onRestored(context: Context, oldWidgetIds: IntArray, newWidgetIds: IntArray) {
        val pending = goAsync()
        widgetScope.launch {
            try {
                WidgetLookStore.move(oldWidgetIds, newWidgetIds)
            } finally {
                pending.finish()
            }
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        val action = intent.action
        if (action != ACTION_WIDGET_TOGGLE && action != ACTION_WIDGET_SECOND && action != ACTION_WIDGET_SERVER) return

        val pending = goAsync()
        val application = context.applicationContext
        val serverId = intent.getStringExtra(EXTRA_SERVER_ID)
        widgetScope.launch {
            try {
                when (action) {
                    ACTION_WIDGET_TOGGLE -> toggle(application)
                    ACTION_WIDGET_SECOND -> second(application)
                    else -> serverId?.let { raise(application, it) }
                }
            } catch (e: Exception) {
                Log.unexpected(TAG, Unexpected.WIDGET_UNPAINTED,
                    "Failed to act on the widget: $e")
            } finally {
                pending.finish()
            }
        }
    }

    private suspend fun RemoteTunnelControl.pressedOn(context: Context): TunnelStateDocument? =
        readState().also { if (it == null) context.refreshConnectionWidget() }

    private suspend fun toggle(context: Context) {
        val control = RemoteTunnelControl(context)
        val state = control.pressedOn(context) ?: return
        val face = widgetFace(
            context.settledStateOf(state),
            hasConfig = state.serverName != null && state.family != null,
            hasConsent = startConsented(context, state),
            anonymous = state.anonymous,
            paused = context.pausedNow(state)
        )
        val outcome = when (face.action) {
            WidgetAction.CONNECT -> control.connect()
            WidgetAction.DISCONNECT -> control.disconnect()
            WidgetAction.RESUME -> {
                context.tellService(TunnelActions.RESUME)
                null
            }
            WidgetAction.OPEN, WidgetAction.NONE -> null
        }
        // A click that needs an activity carries it. A repaint settles a widget drawn with stale consent.
        if (outcome == null || outcome == RemoteOutcome.NO_CONSENT || outcome == RemoteOutcome.NO_CONFIG ||
            outcome == RemoteOutcome.ALREADY_UP
        ) {
            context.refreshConnectionWidget()
        }
    }

    private suspend fun second(context: Context) {
        val state = RemoteTunnelControl(context).pressedOn(context) ?: return
        when (widgetSecondAction(context.settledStateOf(state), context.pausedNow(state), state.alwaysOn == true)) {
            SecondAction.PAUSE -> context.tellService(TunnelActions.PAUSE) {
                putExtra(TunnelExtras.PAUSED_UNTIL, System.currentTimeMillis() + WIDGET_PAUSE_MILLIS)
            }
            SecondAction.RESUME -> context.tellService(TunnelActions.RESUME)
            SecondAction.OPEN -> Unit
        }
        context.refreshConnectionWidget()
    }

    /** The service steps a raised tunnel, which it alone knows to be up. A dropped one is raised from here. */
    private suspend fun raise(context: Context, serverId: String) {
        val control = RemoteTunnelControl(context)
        val state = control.pressedOn(context) ?: return
        if (context.settledStateOf(state) == TunnelState.CONNECTED) {
            context.tellService(TunnelActions.STEP_TO) { putExtra(TunnelExtras.SERVER_ID, serverId) }
            return
        }
        val outcome = control.startServer(serverId)
        if (outcome != RemoteOutcome.STARTING) context.refreshConnectionWidget()
    }
}

internal fun Context.tellService(action: String, extras: Intent.() -> Unit = {}) =
    sendBroadcast(Intent(action).setPackage(packageName).apply(extras))

/**
 * Called wherever the state is written, or the launcher repaints only every half hour. With [only], that widget
 * alone where it still stands: its setup is on no other.
 */
fun Context.refreshConnectionWidget(only: Int? = null) {
    val manager = AppWidgetManager.getInstance(this) ?: return
    val provider = ComponentName(this, ConnectionWidgetProvider::class.java)
    val ids = try {
        manager.getAppWidgetIds(provider)
    } catch (e: Exception) {
        Log.unexpected(TAG, Unexpected.WIDGET_UNPAINTED,
            "Failed to ask for the widgets: $e")
        return
    }
    paintConnectionWidgets(manager, if (only == null) ids else ids.filter { it == only }.toIntArray())
}

/**
 * Paints [ids] from one reading of the state, the look and, before Android 12, the sizes, so a pass that
 * published over a resize paints again. [options] are the ones a resized widget came with.
 */
private fun Context.paintConnectionWidgets(manager: AppWidgetManager, ids: IntArray, options: Bundle? = null) {
    if (ids.isEmpty()) return

    val strings = applicationContext.localized()
    widgetScope.launch(painting) {
        publishLatest({
            Triple(
                TunnelStateFile.read(),
                WidgetLookStore.get(),
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) manager.widgetSizesOf(ids, options) else emptyList()
            )
        }) { (state, look, sizes) ->
            val paint = strings.widgetPaint(state)
            ids.forEachIndexed { index, id ->
                try {
                    manager.updateAppWidget(id, connectionWidgetViews(paint, look.setupOf(id)) { sizes[index] })
                } catch (e: Exception) {
                    Log.unexpected(TAG, Unexpected.WIDGET_UNPAINTED,
                        "Failed to paint the widget: $e")
                }
            }
        }
    }
}

/**
 * Publishes what [read] gives until a read after the publication finds the same: a pass of another
 * process may have read before this one and published after it.
 */
internal suspend fun <T> publishLatest(read: suspend () -> T, publish: (T) -> Unit) {
    var shown = read()
    repeat(REPUBLISHES) {
        publish(shown)
        val now = read()
        if (now == shown) return
        shown = now
    }
}

/**
 * The launcher's size of now, as a pass for an older resize may read after a newer one.
 * [offered] only where none is held yet. In portrait the width is the least and the height the most.
 */
internal fun AppWidgetManager.widgetSizesOf(ids: IntArray, offered: Bundle?): List<WidgetSize> =
    ids.map { id ->
        val held = optionsOf(id)
        val source = if (held != null && held.width() > 0) held else offered
        widgetSizeOf(source?.width() ?: 0, source?.height() ?: 0)
    }

private fun Bundle.width(): Int = getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 0)

private fun Bundle.height(): Int = getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 0)

private fun AppWidgetManager.optionsOf(id: Int): Bundle? = try {
    getAppWidgetOptions(id)
} catch (e: Exception) {
    Log.e(TAG, "Failed to ask for the widget size: $e")
    null
}

/**
 * What every widget of one pass shows, asked of the process, the consent and the launcher once. Its themes and
 * intents are made at the first use and shared by every size.
 */
internal class WidgetPaint(
    val context: Context,
    val state: TunnelStateDocument,
    val settled: TunnelState,
    val face: WidgetFace,
    val second: SecondAction,
    val hasConfig: Boolean,
    val hasConsent: Boolean,
    val paused: Boolean,
    val icon: Int
) {
    val day: Context by lazy { context.inNightMode(Configuration.UI_MODE_NIGHT_NO) }
    val night: Context by lazy { context.inNightMode(Configuration.UI_MODE_NIGHT_YES) }

    /** The service steps no system tunnel to another server, so a list beside one that is not down would do nothing. */
    val heldBySystem: Boolean
        get() = state.family == TunnelFamily.IKEV2 && settled != TunnelState.DISCONNECTED && settled != TunnelState.UNKNOWN

    private val intents = mutableMapOf<WidgetPress, PendingIntent>()

    fun intent(press: WidgetPress): PendingIntent {
        val target = if (opensApp(press)) WidgetPress.Open else press
        return intents.getOrPut(target) { context.intentOf(target) }
    }

    /** A server pressed on a tunnel that is down needs the consent, which only the app may ask for. */
    private fun opensApp(press: WidgetPress): Boolean = when (press) {
        WidgetPress.Main -> face.action == WidgetAction.OPEN
        WidgetPress.Second -> second == SecondAction.OPEN
        is WidgetPress.Server -> !hasConsent && settled != TunnelState.CONNECTED
        WidgetPress.Open, WidgetPress.Servers -> false
    }
}

internal fun Context.widgetPaint(state: TunnelStateDocument): WidgetPaint {
    val hasConfig = state.serverName != null && state.family != null
    val settled = settledStateOf(state)
    val paused = pausedNow(state)
    val consent = startConsented(this, state)
    val face = widgetFace(settled, hasConfig = hasConfig, hasConsent = consent, anonymous = state.anonymous, paused = paused)
    return WidgetPaint(
        context = this,
        state = state,
        settled = settled,
        face = face,
        second = widgetSecondAction(settled, paused, state.alwaysOn == true),
        hasConfig = hasConfig,
        hasConsent = consent,
        paused = paused,
        icon = launcherIcon()
    )
}

/**
 * From Android 12 the launcher picks among all six sizes itself as the widget is resized, so a resize
 * needs no pass. Earlier it is one face, for the [size] the launcher reported.
 */
internal fun connectionWidgetViews(paint: WidgetPaint, setup: WidgetSetup, size: () -> WidgetSize): RemoteViews {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return faceViews(setup.face(size()), paint, setup)
    return RemoteViews(
        WidgetSize.entries.associate { each ->
            SizeF(each.minWidthDp.toFloat(), each.minHeightDp.toFloat()) to faceViews(setup.face(each), paint, setup)
        }
    )
}

private val WidgetFaceKind.layout: Int
    get() = when (this) {
        WidgetFaceKind.RING -> R.layout.widget_connection_compact
        WidgetFaceKind.MARK -> R.layout.widget_face_mark
        WidgetFaceKind.LINE -> R.layout.widget_connection
        WidgetFaceKind.MARK_AND_WORD -> R.layout.widget_face_mark_word
        WidgetFaceKind.TWO_ZONES -> R.layout.widget_face_two_zones
        WidgetFaceKind.STRIP -> R.layout.widget_face_strip
        WidgetFaceKind.SEARCH -> R.layout.widget_face_search
        WidgetFaceKind.BARE -> R.layout.widget_face_bare
        WidgetFaceKind.BIG_BUTTON -> R.layout.widget_face_big_button
        WidgetFaceKind.SERVER_CARD -> R.layout.widget_face_server_card
        WidgetFaceKind.SCENE -> R.layout.widget_face_scene
        WidgetFaceKind.WORD -> R.layout.widget_face_word
        WidgetFaceKind.MINI_APP -> R.layout.widget_face_mini_app
        WidgetFaceKind.GLASS -> R.layout.widget_face_glass
    }

/** The pictures a transparency fades. The ring's disc is its state and stays, the mark's disc is its card. */
internal val WidgetFaceKind.faded: List<Int>
    get() = if (this == WidgetFaceKind.MARK) listOf(R.id.widgetBackground, R.id.widgetDisc) else listOf(R.id.widgetBackground)

/** The state's colour on the word itself, where the face has no dot to carry it. */
private val WidgetFaceKind.tintsState: Boolean
    get() = this in setOf(
        WidgetFaceKind.MARK_AND_WORD,
        WidgetFaceKind.SEARCH,
        WidgetFaceKind.BIG_BUTTON,
        WidgetFaceKind.SERVER_CARD,
        WidgetFaceKind.SCENE,
        WidgetFaceKind.WORD,
        WidgetFaceKind.GLASS
    )

/**
 * Sets every part a face may have: a part its layout lacks is skipped by the launcher. Only the pictures,
 * which travel with the views, are set for the faces that show them.
 */
internal fun faceViews(kind: WidgetFaceKind, paint: WidgetPaint, setup: WidgetSetup): RemoteViews {
    val context = paint.context
    val views = RemoteViews(context.packageName, kind.layout)
    val face = paint.face
    val state = paint.state
    val up = paint.settled == TunnelState.CONNECTED && !paint.paused
    val label = when {
        paint.paused -> context.getString(R.string.paused)
        else -> stateLabel(context, paint.settled)
    }
    val short = when {
        paint.paused -> context.getString(R.string.paused)
        face.tone == WidgetTone.PENDING -> label
        up -> context.getString(R.string.widgetOn)
        else -> context.getString(R.string.widgetOff)
    }
    val word = when {
        paint.paused -> context.getString(R.string.paused)
        face.tone == WidgetTone.PENDING -> label
        up -> context.getString(R.string.widgetWordOn)
        else -> context.getString(R.string.widgetWordOff)
    }
    val server = when {
        !paint.hasConfig -> context.getString(R.string.widgetNoServer)
        face.showsServer -> state.serverName.orEmpty()
        else -> ""
    }
    // A name hidden for the camera still leaves the line something to say.
    val title = server.ifEmpty { context.getString(R.string.widgetLabel) }
    val protocol = state.family?.label.orEmpty()

    with(views) {
        kind.faded.forEach { setInt(it, "setImageAlpha", widgetBackgroundAlpha(setup.transparency)) }
        setTextViewText(R.id.widgetState, when (kind) {
            WidgetFaceKind.TWO_ZONES, WidgetFaceKind.SERVER_CARD -> short
            WidgetFaceKind.WORD -> word
            else -> label
        })
        if (kind.tintsState) textColour(R.id.widgetState, face.tone.colour, paint)
        when (kind) {
            WidgetFaceKind.STRIP, WidgetFaceKind.SERVER_CARD, WidgetFaceKind.GLASS -> setTextViewText(R.id.widgetServer, title)
            else -> {
                setTextViewText(R.id.widgetServer, server)
                setViewVisibility(R.id.widgetServer, if (server.isEmpty()) View.GONE else View.VISIBLE)
            }
        }
        setTextViewText(R.id.widgetProtocol, protocol.ifEmpty { "—" })
        setTextViewText(R.id.widgetServerLabel, context.getString(R.string.widgetServer))
        setTextViewText(R.id.widgetProtocolLabel, context.getString(R.string.widgetProtocol))
        setTextViewText(R.id.widgetSessionLabel, context.getString(R.string.widgetSession))
        tint(R.id.widgetDot, face.tone.colour, paint)
        tint(R.id.widgetHalo, face.tone.colour, paint)
        tint(R.id.widgetRing, face.tone.colour, paint)
        tint(R.id.widgetGlow, face.tone.colour, paint)
        mark(paint, kind)
        session(kind, paint, up, label, protocol)
        switch(face.tone)
        power(paint)
        if (kind == WidgetFaceKind.STRIP || kind == WidgetFaceKind.SERVER_CARD) {
            flag(R.id.widgetFlag, state.country.takeIf { face.showsServer }, paint)
        }
        if (kind.showsServers) servers(kind, paint)
        if (kind == WidgetFaceKind.TWO_ZONES || kind == WidgetFaceKind.MINI_APP) second(paint)
        setContentDescription(R.id.widgetRoot, listOf(label, server).filter { it.isNotEmpty() }.joinToString(", "))
        setOnClickPendingIntent(R.id.widgetRoot, paint.intent(setup.tap.press))
    }
    return views
}

/** The session's clock where it runs, its state in the same place where it does not. */
private fun RemoteViews.session(kind: WidgetFaceKind, paint: WidgetPaint, up: Boolean, label: String, protocol: String) {
    val since = paint.state.connectedSince.takeIf { up && it > 0L }
    if (since != null) {
        val format = if (kind == WidgetFaceKind.BARE) "VPN · %s" else null
        setChronometer(R.id.widgetTimer, since, format, true)
        setViewVisibility(R.id.widgetTimer, View.VISIBLE)
    } else {
        setChronometer(R.id.widgetTimer, SystemClock.elapsedRealtime(), null, false)
        setViewVisibility(R.id.widgetTimer, View.GONE)
    }
    val detail = when (kind) {
        WidgetFaceKind.STRIP -> if (since != null) protocol.takeIf { it.isNotEmpty() }?.let { " · $it" }.orEmpty() else label
        WidgetFaceKind.SERVER_CARD -> if (since != null) "" else label
        WidgetFaceKind.SCENE -> if (since != null) "" else "—"
        WidgetFaceKind.GLASS -> protocol.takeIf { it.isNotEmpty() }?.let { if (since != null) " · $it" else it }.orEmpty()
        else -> ""
    }
    setTextViewText(R.id.widgetDetail, detail)
    setViewVisibility(R.id.widgetDetail, if (detail.isEmpty()) View.GONE else View.VISIBLE)
    if (kind == WidgetFaceKind.BARE) setViewVisibility(R.id.widgetState, if (since != null) View.GONE else View.VISIBLE)
    if (kind == WidgetFaceKind.MINI_APP && since != null) {
        setTextViewText(R.id.widgetServer, paint.state.serverName?.takeIf { paint.face.showsServer }?.let { " · $it" }.orEmpty())
    }
}

/** The launcher's own icon while the tunnel is up, the silhouette in the idle colour otherwise. */
private fun RemoteViews.mark(paint: WidgetPaint, kind: WidgetFaceKind) {
    if (kind == WidgetFaceKind.RING) {
        glyph(R.id.widgetGlyph, paint.context.launcherMarkColor(), paint)
        return
    }
    val coloured = paint.face.tone != WidgetTone.IDLE
    setImageViewResource(R.id.widgetIcon, paint.icon)
    setInt(R.id.widgetIcon, "setImageAlpha", if (paint.face.tone == WidgetTone.PENDING) PENDING_ALPHA else OPAQUE_ALPHA)
    setViewVisibility(R.id.widgetIcon, if (coloured) View.VISIBLE else View.GONE)
    setViewVisibility(R.id.widgetGlyph, if (coloured) View.GONE else View.VISIBLE)
    tint(R.id.widgetGlyph, R.color.widgetIdle, paint)
}

private const val PENDING_ALPHA = 128
private const val OPAQUE_ALPHA = 255

private fun RemoteViews.switch(tone: WidgetTone) {
    setImageViewResource(R.id.widgetSwitch, when (tone) {
        WidgetTone.CONNECTED -> R.drawable.widget_switch_on
        WidgetTone.PENDING -> R.drawable.widget_switch_pending
        WidgetTone.IDLE -> R.drawable.widget_switch_off
    })
}

/** Filled with the state while the tunnel is up or moving, a raised disc while it is down. */
private fun RemoteViews.power(paint: WidgetPaint) {
    val tone = paint.face.tone
    val lit = tone != WidgetTone.IDLE
    tint(R.id.widgetPower, if (lit) tone.colour else R.color.widgetRaised, paint)
    tint(R.id.widgetPowerIcon, if (lit) R.color.widgetOnState else R.color.widgetTextPrimary, paint)
}

private fun RemoteViews.flag(viewId: Int, country: String?, paint: WidgetPaint) {
    val bitmap = country?.let { paint.context.widgetFlag(it) }
    if (bitmap != null) setImageViewBitmap(viewId, bitmap) else setImageViewResource(viewId, paint.icon)
}

/**
 * The raised server first, then the rest of its group. A press steps or raises: the service steps a tunnel
 * that is up, and a tunnel that is down is raised here, unless the consent is missing and only the app may ask.
 */
private fun RemoteViews.servers(kind: WidgetFaceKind, paint: WidgetPaint) {
    val listed = paint.state.servers.takeIf { paint.face.showsServer && !paint.heldBySystem }.orEmpty()
    val raisedId = paint.state.serverId
    val up = paint.settled == TunnelState.CONNECTED && !paint.paused
    if (kind == WidgetFaceKind.MINI_APP) {
        repeat(ROWS.size) { index ->
            val row = listed.getOrNull(index)
            val rowId = ROWS[index]
            if (row == null) {
                setViewVisibility(rowId, View.GONE)
                return@repeat
            }
            val raised = row.id == raisedId
            setViewVisibility(rowId, View.VISIBLE)
            setInt(rowId, "setBackgroundResource", if (raised && up) R.drawable.widget_chip else 0)
            flag(ROW_FLAGS[index], row.country, paint)
            setTextViewText(ROW_NAMES[index], row.name)
            setTextViewText(ROW_DETAILS[index], row.family?.label.orEmpty())
            val markId = ROW_MARKS[index]
            if (raised && up) {
                setImageViewResource(markId, R.drawable.widget_dot)
                tint(markId, R.color.widgetConnected, paint)
            } else {
                setImageViewResource(markId, R.drawable.ic_widget_chevron)
                tint(markId, R.color.widgetTextSecondary, paint)
            }
            setContentDescription(rowId, row.name)
            setOnClickPendingIntent(rowId, paint.intent(WidgetPress.Server(row.id)))
        }
        val next = listed.getOrNull(1)
        setViewVisibility(R.id.widgetNext, if (next == null) View.GONE else View.VISIBLE)
        setTextViewText(R.id.widgetNextText, paint.context.getString(R.string.nextServer))
        next?.let { setOnClickPendingIntent(R.id.widgetNext, paint.intent(WidgetPress.Server(it.id))) }
        return
    }
    val others = listed.filter { it.id != raisedId }
    repeat(CHIPS.size) { index ->
        val chip = others.getOrNull(index)
        val chipId = CHIPS[index]
        if (chip == null) {
            setViewVisibility(chipId, View.INVISIBLE)
            return@repeat
        }
        setViewVisibility(chipId, View.VISIBLE)
        flag(CHIP_FLAGS[index], chip.country, paint)
        setTextViewText(CHIP_NAMES[index], chip.name)
        setContentDescription(chipId, chip.name)
        setOnClickPendingIntent(chipId, paint.intent(WidgetPress.Server(chip.id)))
    }
}

/** The pause, the way back from it, or the app where a pause cannot be had. */
private fun RemoteViews.second(paint: WidgetPaint) {
    val (icon, text) = when (paint.second) {
        SecondAction.PAUSE -> R.drawable.ic_widget_pause to R.string.widgetPause
        SecondAction.RESUME -> R.drawable.ic_widget_play to R.string.widgetResume
        SecondAction.OPEN -> R.drawable.ic_widget_open to R.string.vpnOpenApp
    }
    setImageViewResource(R.id.widgetSecondIcon, icon)
    setTextViewText(R.id.widgetSecondText, paint.context.getString(text))
    setContentDescription(R.id.widgetSecond, paint.context.getString(text))
    setOnClickPendingIntent(R.id.widgetSecond, paint.intent(WidgetPress.Second))
}

private val ROWS = listOf(R.id.widgetRow0, R.id.widgetRow1, R.id.widgetRow2, R.id.widgetRow3)
private val ROW_FLAGS = listOf(R.id.widgetRowFlag0, R.id.widgetRowFlag1, R.id.widgetRowFlag2, R.id.widgetRowFlag3)
private val ROW_NAMES = listOf(R.id.widgetRowName0, R.id.widgetRowName1, R.id.widgetRowName2, R.id.widgetRowName3)
private val ROW_DETAILS = listOf(R.id.widgetRowDetail0, R.id.widgetRowDetail1, R.id.widgetRowDetail2, R.id.widgetRowDetail3)
private val ROW_MARKS = listOf(R.id.widgetRowMark0, R.id.widgetRowMark1, R.id.widgetRowMark2, R.id.widgetRowMark3)
private val CHIPS = listOf(R.id.widgetChip0, R.id.widgetChip1, R.id.widgetChip2)
private val CHIP_FLAGS = listOf(R.id.widgetChipFlag0, R.id.widgetChipFlag1, R.id.widgetChipFlag2)
private val CHIP_NAMES = listOf(R.id.widgetChipName0, R.id.widgetChipName1, R.id.widgetChipName2)

/** Both halves of the palette from Android 12, or the colour keeps the theme of the last paint. */
private fun RemoteViews.tint(viewId: Int, colour: Int, paint: WidgetPaint) =
    themed(viewId, "setColorFilter", paint) { ContextCompat.getColor(it, colour) }

private fun RemoteViews.textColour(viewId: Int, colour: Int, paint: WidgetPaint) =
    themed(viewId, "setTextColor", paint) { ContextCompat.getColor(it, colour) }

private fun RemoteViews.themed(viewId: Int, method: String, paint: WidgetPaint, colourOn: (Context) -> Int) {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
        setInt(viewId, method, colourOn(paint.context))
        return
    }
    setColorInt(viewId, method, colourOn(paint.day), colourOn(paint.night))
}

/** The mark's colour lifted off the surface of each theme, the silhouette, which has none, is drawn like text. */
private fun RemoteViews.glyph(viewId: Int, mark: Int?, paint: WidgetPaint) =
    themed(viewId, "setColorFilter", paint) { theme ->
        val surface = ContextCompat.getColor(theme, R.color.widgetSurface)
        mark?.let { contrastingOn(it, surface) } ?: ContextCompat.getColor(theme, R.color.widgetTextPrimary)
    }

private fun Context.inNightMode(night: Int): Context =
    createConfigurationContext(
        Configuration(resources.configuration).apply {
            uiMode = (uiMode and Configuration.UI_MODE_NIGHT_MASK.inv()) or night
        }
    )

internal val WidgetTone.colour: Int
    get() = when (this) {
        WidgetTone.CONNECTED -> R.color.widgetConnected
        WidgetTone.PENDING -> R.color.widgetPending
        WidgetTone.IDLE -> R.color.widgetIdle
    }

private val WidgetTap.press: WidgetPress
    get() = when (this) {
        WidgetTap.TOGGLE -> WidgetPress.Main
        WidgetTap.OPEN_APP -> WidgetPress.Open
        WidgetTap.OPEN_SERVERS -> WidgetPress.Servers
    }

/** Each server its own intent: the data tells them apart, which extras alone do not. */
private fun Context.intentOf(press: WidgetPress): PendingIntent = when (press) {
    WidgetPress.Main -> broadcast(ACTION_WIDGET_TOGGLE, TOGGLE_REQUEST_CODE)
    WidgetPress.Second -> broadcast(ACTION_WIDGET_SECOND, SECOND_REQUEST_CODE)
    WidgetPress.Open -> activity(OPEN_REQUEST_CODE, appLaunchIntent())
    // Through the shortcut screen, which no other app can start, so the link is taken as the app's own.
    WidgetPress.Servers -> activity(
        SERVERS_REQUEST_CODE,
        Intent(ACTION_COMMAND_SHORTCUT, SERVERS_LINK.toUri()).setComponent(ComponentName(this, CommandShortcutActivity::class.java))
    )
    is WidgetPress.Server ->
        broadcast(ACTION_WIDGET_SERVER, SERVER_REQUEST_CODE, Uri.fromParts("verqis-widget", press.id, null)) {
            putExtra(EXTRA_SERVER_ID, press.id)
        }
}

private fun Context.activity(requestCode: Int, intent: Intent): PendingIntent =
    PendingIntent.getActivity(
        this,
        requestCode,
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
    )

private fun Context.broadcast(action: String, requestCode: Int, data: Uri? = null, extras: Intent.() -> Unit = {}): PendingIntent =
    PendingIntent.getBroadcast(
        this,
        requestCode,
        Intent(this, ConnectionWidgetProvider::class.java)
            .setAction(action)
            .setData(data)
            .setPackage(packageName)
            .apply(extras),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
    )
