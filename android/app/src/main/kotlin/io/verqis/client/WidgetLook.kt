package io.verqis.client

import android.app.Application
import android.content.Context
import androidx.annotation.VisibleForTesting
import io.verqis.client.ProtoStore
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.getAndUpdate
import kotlinx.coroutines.flow.update
import kotlinx.serialization.Serializable

private const val TAG = "WidgetLook"
private const val STORE_FILE_NAME = "widgetLook"

const val WIDGET_TRANSPARENCY_STEP = 10
const val WIDGET_TRANSPARENCY_MAX = 100

/**
 * Edited by the appearance screen and the widget's configure screen, and read by the tunnel process that
 * paints the widget too, so it is neither in Flutter's preferences nor in `SharedPreferences`.
 * [transparency] is what a widget placed from now on starts with.
 */
@Serializable
data class WidgetLook(
    val transparency: Int = 0,
    val widgets: Map<Int, WidgetSetup> = emptyMap()
) {
    fun setupOf(id: Int): WidgetSetup = widgets[id] ?: WidgetSetup(transparency = transparency)

    /** The appearance screen's slider speaks for every widget, the ones placed already too. */
    fun withTransparencyForAll(percent: Int): WidgetLook {
        val value = widgetTransparencyOf(percent)
        return WidgetLook(value, widgets.mapValues { (_, setup) -> setup.copy(transparency = value) })
    }
}

object WidgetLookStore {
    private val documents = ProtoStore(STORE_FILE_NAME, WidgetLook(), WidgetLook.serializer(), TAG)

    @Volatile
    private var transparencies: LatestWriter<Int>? = null

    /** Setups not written yet, the newest of each widget. */
    private val pending = MutableStateFlow<Map<Int, WidgetSetup>>(emptyMap())

    /** Writes everything in [pending], so a setup taken back meanwhile is not written by a retry. */
    @Volatile
    private var setups: LatestWriter<Unit>? = null

    fun init(app: Application) {
        documents.init(app)
        transparencies = LatestWriter(widgetScope) { app.setWidgetTransparency(it) }
        pending.value = emptyMap()
        setups = LatestWriter(widgetScope) { app.writePendingSetups() }
    }

    /** For a slider: the steps are written in the order they were taken, and only the newest if they pile up. */
    fun offerTransparency(percent: Int) = transparencyWriter().offer(percent)

    /** Answers whether the value was written. A slider step still being retried cannot land over it later. */
    suspend fun writeTransparency(percent: Int): Boolean = transparencyWriter().writeNow(percent)

    /** One widget's faces and transparency, as the configure screen changes them. */
    fun offerSetup(id: Int, setup: WidgetSetup) {
        pending.update { it + (id to setup.copy(transparency = widgetTransparencyOf(setup.transparency))) }
        setupWriter().offer(Unit)
    }

    private suspend fun Context.writePendingSetups(): Boolean {
        var taken = emptyMap<Int, WidgetSetup>()
        val written = update { look ->
            taken = pending.value
            look.copy(widgets = look.widgets + taken)
        }
        if (!written) return false
        pending.update { now -> now.filterNot { (id, setup) -> taken[id] === setup } }
        taken.keys.forEach { refreshConnectionWidget(it) }
        return true
    }

    @VisibleForTesting
    internal suspend fun setupsWritten() = setupWriter().settled()

    private fun setupWriter() = checkNotNull(setups) { "$STORE_FILE_NAME is used before init" }

    private fun transparencyWriter() = checkNotNull(transparencies) { "$STORE_FILE_NAME is used before init" }

    suspend fun get(): WidgetLook = documents.get()

    /** Answers whether the look was written. */
    suspend fun update(change: (WidgetLook) -> WidgetLook): Boolean = documents.update(change)

    /** A removed widget's setup would outlive it, and a new one may be given its id. */
    suspend fun forget(ids: IntArray): Boolean {
        pending.update { it - ids.toSet() }
        return update { look -> look.copy(widgets = look.widgets - ids.toSet()) }
    }

    /** A restored home screen brings its widgets back under new ids. */
    suspend fun move(from: IntArray, to: IntArray): Boolean {
        val carried = pending.getAndUpdate { it.moved(from, to) }.filterKeys(from::contains).moved(from, to)
        if (carried.isNotEmpty()) setupWriter().offer(Unit)
        return update { look -> look.copy(widgets = look.widgets.moved(from, to) + carried) }
    }

    private fun Map<Int, WidgetSetup>.moved(from: IntArray, to: IntArray): Map<Int, WidgetSetup> {
        val moved = from.indices.mapNotNull { index -> this[from[index]]?.let { to.getOrNull(index)?.to(it) } }
        return this - from.toSet() + moved
    }
}

/** Answers whether the look was written. A written one is on every widget at once. */
private suspend fun Context.setWidgetTransparency(percent: Int): Boolean {
    val written = WidgetLookStore.update { it.withTransparencyForAll(percent) }
    if (written) refreshConnectionWidget()
    return written
}

/** On the step, inside the range: a value from an older build or a stray caller is not trusted. */
fun widgetTransparencyOf(percent: Int): Int {
    val inRange = percent.coerceIn(0, WIDGET_TRANSPARENCY_MAX)
    return (inRange + WIDGET_TRANSPARENCY_STEP / 2) / WIDGET_TRANSPARENCY_STEP * WIDGET_TRANSPARENCY_STEP
}

/** For `ImageView.setImageAlpha`, 0 to 255. */
fun widgetBackgroundAlpha(transparency: Int): Int =
    (WIDGET_TRANSPARENCY_MAX - widgetTransparencyOf(transparency)) * 255 / WIDGET_TRANSPARENCY_MAX
