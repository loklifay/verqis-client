package io.verqis.client.protocol

import android.system.ErrnoException
import java.net.UnknownHostException
import org.json.JSONException

/** What Dart picks the words for a failure by. The strings change only together with Dart. */
enum class ErrorCode(val wire: String) {
    TUNNEL_ERROR("tunnel_error"),
    HANDSHAKE_TIMEOUT("handshake_timeout"),
    PERMISSION_DENIED("permission_denied"),
    INVALID_CONFIG("invalid_config"),
    ALREADY_RUNNING("already_running"),
    SERVICE_UNAVAILABLE("service_unavailable"),
    PAUSE_UNAVAILABLE("pause_unavailable"),
    ENGINE_STOPPED("engine_stopped"),
    PORT_UNAVAILABLE("port_unavailable"),
    SYSTEM_TUNNEL_UNAVAILABLE("system_tunnel_unavailable"),
    IKE_REFUSED("ike_refused"),
    IKE_CREDENTIALS("ike_credentials"),
    SERVER_UNRESOLVED("server_unresolved"),
    LOG_NOT_CLEARED("log_not_cleared"),
    REQUEST_TOO_LARGE("request_too_large");

    companion object {
        /**
         * The code the service sends for a failed raise. The message never becomes a code: it is
         * for the log only. An [Error] is outside this on purpose and takes the process down.
         */
        fun of(failure: Exception): ErrorCode = when (failure) {
            is CodedException -> failure.code
            is PortBusyException -> PORT_UNAVAILABLE
            is BadConfigException, is JSONException -> INVALID_CONFIG
            is UnknownHostException -> SERVER_UNRESOLVED
            else -> TUNNEL_ERROR
        }
    }
}

/** A step of a session coming up, in the words the desktop service uses too. */
enum class SessionStep(val wire: String) {
    /** The network a start waited for. One that did not wait has none. */
    NETWORK("network"),

    /** The server's name is an address. */
    RESOLVED("resolved"),
    INTERFACE("interface"),

    /** The first answer of the server, known only where a session is up by its handshake. */
    ANSWERED("answered");

    companion object {
        fun of(wire: String): SessionStep? = entries.firstOrNull { it.wire == wire }
    }
}

/**
 * How far a failed session got, in the words the desktop service uses too. Only a bare
 * [ErrorCode.TUNNEL_ERROR] carries one: any other code already says what failed.
 */
enum class FailureStage(val wire: String) {
    /** The engine, its interface or its core did not come up or come back. */
    ENGINE("engine"),

    /** The engine, or the system holding the session, ended it on its own. */
    ENGINE_EXITED("engine_exited"),

    /** A fault of this code rather than of the engine or the network. */
    PANIC("panic");

    companion object {
        fun ofRaise(failure: Exception): FailureStage? = when {
            ErrorCode.of(failure) != ErrorCode.TUNNEL_ERROR -> null
            failure is RuntimeException -> PANIC
            else -> ENGINE
        }
    }
}

/** The OS error number somewhere under [failure]: a number, never a message, so it may be kept. */
fun systemErrorOf(failure: Throwable?): Int? =
    generateSequence(failure) { it.cause.takeUnless { cause -> cause === it } }
        .filterIsInstance<ErrnoException>()
        .firstOrNull()
        ?.errno

/** What an engine says when its session fails while it runs. */
data class EngineFailure(
    val message: String,
    val code: ErrorCode,
    val stage: FailureStage? = null,
    val systemError: Int? = null
)

/** The failures an engine or the config reading reports, one family apart from other exceptions. */
sealed class TunnelFailure(message: String?, cause: Throwable?) : Exception(message, cause)

/** The config does not parse, contradicts itself, or names what this build cannot raise. */
class BadConfigException(message: String, cause: Throwable? = null) : TunnelFailure(message, cause)

/** The interface was not built, the core did not start, or the engine refused the descriptor. */
class RaiseException(message: String, cause: Throwable? = null) : TunnelFailure(message, cause)

/** A running session cannot do what was asked: a re-raise with no config kept, a mode the engine lacks. */
class SessionException(message: String, cause: Throwable? = null) : TunnelFailure(message, cause)

/** The listener address of a proxy port does not open. */
class PortBusyException(message: String, cause: Throwable? = null) : TunnelFailure(message, cause)

/** Carries its code explicitly, without a message the code is the message. */
class CodedException(
    val code: ErrorCode,
    message: String? = null,
    cause: Throwable? = null
) : TunnelFailure(message ?: code.wire, cause)

/**
 * Parses one value of the config field [field] so that an unreadable value ends as a bad config
 * naming the field rather than as a tunnel error. Anything else passes through untouched.
 */
inline fun <T> parsedField(field: String, parse: () -> T): T =
    try {
        parse()
    } catch (e: IllegalArgumentException) {
        throw BadConfigException("The config field $field holds an unreadable value", e)
    } catch (e: UnknownHostException) {
        throw BadConfigException("The config field $field holds an unreadable value", e)
    }

/** A name that resolves nowhere is a failed raise of its own code, as the service reports one. */
inline fun <T> raising(block: () -> T): T =
    try {
        block()
    } catch (e: UnknownHostException) {
        throw CodedException(ErrorCode.SERVER_UNRESOLVED, "The server's name did not resolve", e)
    }
