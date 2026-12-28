package io.verqis.client.protocol

import android.os.Bundle
import io.verqis.client.util.Log
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

private const val TAG = "TunnelState"

/**
 * The order is a contract: the ordinal is the state's number in the status message and in the
 * `vpnState` file other processes read, and [wire] is what Dart and outside apps compare.
 */
enum class TunnelState {
    DISCONNECTED,
    CONNECTED,
    CONNECTING,
    DISCONNECTING,
    RECONNECTING,

    /** Nobody has said yet: the screen before the service's first status, the service before its first raise. */
    UNKNOWN,

    /** Asked up, with no network open to the app yet: nothing is raised, and a stop ends the wait. */
    WAITING;

    val wire: String get() = name.lowercase()

    fun putInto(status: Bundle) {
        status.putInt(STATUS_KEY, ordinal)
    }

    companion object {
        const val STATUS_KEY = "state"

        fun ofNumber(number: Int): TunnelState =
            entries.getOrNull(number) ?: UNKNOWN.also { Log.w(TAG, "An unknown state number $number reads as unknown") }

        /** An absent key is number zero, disconnected. */
        fun of(status: Bundle): TunnelState = ofNumber(status.getInt(STATUS_KEY, DISCONNECTED.ordinal))
    }
}

/**
 * The session state the service creates and hands the engine, both write it. Equal values are not
 * published again, so a disconnected written over disconnected reaches no subscriber.
 */
class SessionState(initial: TunnelState = TunnelState.UNKNOWN) {
    private val cell = MutableStateFlow(initial)

    val flow: StateFlow<TunnelState> = cell.asStateFlow()

    val value: TunnelState get() = cell.value

    fun set(state: TunnelState) {
        cell.value = state
    }

    /**
     * The engine's word that its session is up, taken only while a raise is under way. One atomic
     * step: a stop on another thread may be writing at the same moment, and a raise that finished
     * after it must not start anything over a dying session.
     */
    fun announceUp(): Boolean {
        while (true) {
            val now = cell.value
            when (now) {
                TunnelState.CONNECTED -> return true
                TunnelState.CONNECTING, TunnelState.RECONNECTING ->
                    if (cell.compareAndSet(now, TunnelState.CONNECTED)) return true
                else -> {
                    Log.d(TAG, "The session came up while ${now.wire}, which stays")
                    return false
                }
            }
        }
    }
}
