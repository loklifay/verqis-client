package io.verqis.client

import io.verqis.client.protocol.TunnelState
import kotlinx.serialization.Serializable

/** The six sizes a face is drawn for, by the cells of a launcher grid. Their names are stored. */
enum class WidgetSize(val columns: Int, val rows: Int, val minWidthDp: Int, val minHeightDp: Int) {
    ONE_BY_ONE(1, 1, 40, 40),
    TWO_BY_ONE(2, 1, TWO_COLUMNS_DP, 40),
    FOUR_BY_ONE(4, 1, FOUR_COLUMNS_DP, 40),
    TWO_BY_TWO(2, 2, TWO_COLUMNS_DP, TWO_ROWS_DP),
    FOUR_BY_TWO(4, 2, FOUR_COLUMNS_DP, TWO_ROWS_DP),
    FOUR_BY_THREE(4, 3, FOUR_COLUMNS_DP, THREE_ROWS_DP);

    val label: String get() = "$columns×$rows"
}

/** Launchers differ by a cell, so the bounds sit between the common sizes of two and three cells. */
private const val TWO_COLUMNS_DP = 110
private const val FOUR_COLUMNS_DP = 250
private const val TWO_ROWS_DP = 100
private const val THREE_ROWS_DP = 180

/** A size no face fits takes the next smaller one: a tall single column is a single cell. */
fun widgetSizeOf(widthDp: Int, heightDp: Int): WidgetSize {
    val wide = when {
        widthDp >= FOUR_COLUMNS_DP -> 4
        widthDp >= TWO_COLUMNS_DP -> 2
        else -> 1
    }
    val tall = when {
        heightDp >= THREE_ROWS_DP -> 3
        heightDp >= TWO_ROWS_DP -> 2
        else -> 1
    }
    return when {
        wide == 1 -> WidgetSize.ONE_BY_ONE
        tall == 1 -> if (wide == 2) WidgetSize.TWO_BY_ONE else WidgetSize.FOUR_BY_ONE
        wide == 2 -> WidgetSize.TWO_BY_TWO
        tall == 2 -> WidgetSize.FOUR_BY_TWO
        else -> WidgetSize.FOUR_BY_THREE
    }
}

/** Every face of a size, in the order the configure screen pages through them. Their names are stored. */
enum class WidgetFaceKind(val size: WidgetSize, val showsServers: Boolean = false) {
    RING(WidgetSize.ONE_BY_ONE),
    MARK(WidgetSize.ONE_BY_ONE),
    LINE(WidgetSize.TWO_BY_ONE),
    MARK_AND_WORD(WidgetSize.TWO_BY_ONE),
    TWO_ZONES(WidgetSize.TWO_BY_ONE),
    STRIP(WidgetSize.FOUR_BY_ONE),
    SEARCH(WidgetSize.FOUR_BY_ONE),
    BARE(WidgetSize.FOUR_BY_ONE),
    BIG_BUTTON(WidgetSize.TWO_BY_TWO),
    SERVER_CARD(WidgetSize.TWO_BY_TWO),
    SCENE(WidgetSize.FOUR_BY_TWO),
    WORD(WidgetSize.FOUR_BY_TWO),
    MINI_APP(WidgetSize.FOUR_BY_THREE, showsServers = true),
    GLASS(WidgetSize.FOUR_BY_THREE, showsServers = true);

    companion object {
        fun of(size: WidgetSize): List<WidgetFaceKind> = entries.filter { it.size == size }

        fun default(size: WidgetSize): WidgetFaceKind = when (size) {
            WidgetSize.ONE_BY_ONE -> MARK
            WidgetSize.TWO_BY_ONE -> MARK_AND_WORD
            WidgetSize.FOUR_BY_ONE -> STRIP
            WidgetSize.TWO_BY_TWO -> BIG_BUTTON
            WidgetSize.FOUR_BY_TWO -> SCENE
            WidgetSize.FOUR_BY_THREE -> MINI_APP
        }
    }
}

/** One widget's choice. Faces are kept by name, so a face renamed or removed falls back to the default. */
@Serializable
data class WidgetSetup(
    val faces: Map<String, String> = emptyMap(),
    val transparency: Int = 0,
    val tap: WidgetTap = WidgetTap.TOGGLE
) {
    fun face(size: WidgetSize): WidgetFaceKind =
        faces[size.name]
            ?.let { name -> WidgetFaceKind.entries.firstOrNull { it.name == name } }
            ?.takeIf { it.size == size }
            ?: WidgetFaceKind.default(size)

    fun with(face: WidgetFaceKind): WidgetSetup = copy(faces = faces + (face.size.name to face.name))
}

/** What a press on the face as a whole does. The second zone and the server rows keep their own. */
enum class WidgetTap { TOGGLE, OPEN_APP, OPEN_SERVERS }

sealed interface WidgetPress {
    /** The face as a whole: raises, drops or, during a pause, comes back. */
    data object Main : WidgetPress

    /** The second zone: a pause where one can be had, a return from it, else the app. */
    data object Second : WidgetPress

    data object Open : WidgetPress

    /** The app on its list of servers. */
    data object Servers : WidgetPress

    /** Steps to the server on a raised tunnel, raises it on a dropped one. */
    data class Server(val id: String) : WidgetPress
}

enum class SecondAction { PAUSE, RESUME, OPEN }

/** The default of the app's duration wheels, the length a single press can mean. */
const val WIDGET_PAUSE_MILLIS = 15 * 60 * 1000L

/** An always-on VPN comes back within seconds, so a pause would not hold under one. */
fun widgetSecondAction(state: TunnelState, paused: Boolean, alwaysOn: Boolean): SecondAction = when {
    paused -> SecondAction.RESUME
    state == TunnelState.CONNECTED && !alwaysOn -> SecondAction.PAUSE
    else -> SecondAction.OPEN
}
