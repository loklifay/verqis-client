package io.verqis.client

import io.verqis.client.protocol.TunnelState
import io.verqis.client.protocol.TunnelState.CONNECTED
import io.verqis.client.protocol.TunnelState.CONNECTING
import io.verqis.client.protocol.TunnelState.DISCONNECTED
import io.verqis.client.protocol.TunnelState.DISCONNECTING
import io.verqis.client.protocol.TunnelState.RECONNECTING
import io.verqis.client.protocol.TunnelState.UNKNOWN
import io.verqis.client.protocol.TunnelState.WAITING
import kotlin.math.pow
import kotlin.math.roundToInt

enum class WidgetAction {
    CONNECT,

    DISCONNECT,

    /** No config, or no VPN consent, which only an activity started by the press may ask for. */
    OPEN,

    /** A second press would only race the transition under way. */
    NONE,

    /** Ends a pause early: the face of a paused tunnel says so, and a press means coming back. */
    RESUME
}

/**
 * Raising a tunnel writes «connecting» before the service starts. A widget that checked at
 * once would blink «disconnected» over every connection it started.
 */
const val WIDGET_STATE_GRACE_MILLIS = 15_000L

/**
 * Only the tunnel process writes the file, and its last word outlives it. A negative
 * [ageMillis] is a reboot since: `elapsedRealtime` starts over.
 */
fun widgetSettledState(
    written: TunnelState,
    ageMillis: Long,
    serviceAlive: Boolean
): TunnelState = when {
    written == DISCONNECTED || written == UNKNOWN -> written
    serviceAlive -> written
    ageMillis in 0 until WIDGET_STATE_GRACE_MILLIS -> written
    else -> DISCONNECTED
}

enum class WidgetTone { CONNECTED, PENDING, IDLE }

data class WidgetFace(
    val action: WidgetAction,
    val tone: WidgetTone,

    /** Off under the privacy mode: a home screen is one glance away from any camera in the room. */
    val showsServer: Boolean
)

fun widgetFace(
    state: TunnelState,
    hasConfig: Boolean,
    hasConsent: Boolean,
    anonymous: Boolean,
    paused: Boolean = false
): WidgetFace {
    if (paused) return WidgetFace(WidgetAction.RESUME, WidgetTone.IDLE, showsServer = hasConfig && !anonymous)
    val tone = when (state) {
        CONNECTED -> WidgetTone.CONNECTED
        CONNECTING, DISCONNECTING, RECONNECTING, WAITING -> WidgetTone.PENDING
        DISCONNECTED, UNKNOWN -> WidgetTone.IDLE
    }
    // Dropping a tunnel needs no consent.
    val action = when {
        state == CONNECTED || state == RECONNECTING || state == WAITING -> WidgetAction.DISCONNECT
        state == CONNECTING || state == DISCONNECTING -> WidgetAction.NONE
        !hasConfig || !hasConsent -> WidgetAction.OPEN
        else -> WidgetAction.CONNECT
    }
    return WidgetFace(
        action = action,
        tone = tone,
        showsServer = hasConfig && !anonymous
    )
}

/** WCAG's floor for a graphic: the glyph has to read, not to be read. */
const val WIDGET_GLYPH_CONTRAST = 3.0

private const val CONTRAST_STEP = 0.05

/**
 * [colour] moved towards white on a dark [surface] and towards black on a light one, the least that
 * reaches [ratio]. Both are `0xAARRGGBB`, the result is opaque.
 */
fun contrastingOn(colour: Int, surface: Int, ratio: Double = WIDGET_GLYPH_CONTRAST): Int {
    val towards = if (luminance(surface) < 0.5) 0xFFFFFF else 0x000000
    var share = 0.0
    var mixed = colour or OPAQUE
    while (contrast(mixed, surface) < ratio && share < 1.0) {
        share = minOf(1.0, share + CONTRAST_STEP)
        mixed = mix(colour, towards, share)
    }
    return mixed
}

private const val OPAQUE = 0xFF shl 24

private fun mix(from: Int, to: Int, share: Double): Int {
    fun channel(shift: Int): Int {
        val a = (from shr shift) and 0xFF
        val b = (to shr shift) and 0xFF
        return (a + (b - a) * share).roundToInt()
    }
    return OPAQUE or (channel(16) shl 16) or (channel(8) shl 8) or channel(0)
}

private fun contrast(first: Int, second: Int): Double {
    val lighter = maxOf(luminance(first), luminance(second))
    val darker = minOf(luminance(first), luminance(second))
    return (lighter + 0.05) / (darker + 0.05)
}

private fun luminance(colour: Int): Double {
    fun linear(shift: Int): Double {
        val encoded = ((colour shr shift) and 0xFF) / 255.0
        return if (encoded <= 0.04045) encoded / 12.92 else ((encoded + 0.055) / 1.055).pow(2.4)
    }
    return 0.2126 * linear(16) + 0.7152 * linear(8) + 0.0722 * linear(0)
}
