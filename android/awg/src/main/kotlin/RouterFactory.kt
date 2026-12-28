package io.verqis.client.awg

import io.verqis.client.protocol.EngineSession
import io.verqis.client.protocol.RaiseException
import io.verqis.client.util.Log
import io.verqis.client.engines.awgrouter.Awgrouter
import io.verqis.client.engines.awgrouter.Binder
import io.verqis.client.engines.awgrouter.Logger
import io.verqis.client.engines.awgrouter.Protector
import io.verqis.client.engines.awgrouter.Router

private const val ROUTER_TAG = "awgRouter"

/** No fallback to the descriptor path: a zone rule that silently stops applying looks like everything working. */
internal fun newRouter(
    tag: String,
    protect: (Int) -> Boolean,
    bind: (Int, Long) -> Boolean
): Router = try {
    Log.i(tag, "awg router ${Awgrouter.getVersion()}")
    Log.followAliasKey { key -> Awgrouter.setLogAliasKey(key ?: ByteArray(0)) }
    Router(
        Protector { descriptor -> protect(descriptor) },
        Binder { descriptor, channel -> bind(descriptor, channel) },
        Logger { message -> Log.i(ROUTER_TAG, message) }
    )
} catch (e: LinkageError) {
    throw RaiseException("The traffic classifier is missing from this build: ${e.message}")
}

/**
 * Raises a proxy session's router where none is up, under the session's gate: the address it
 * listens on, or null when it did not come up and nothing is left up.
 */
internal fun EngineSession<Router>.raiseListener(
    tag: String,
    ticket: Int,
    protect: (Int) -> Boolean,
    bind: (Int, Long) -> Boolean,
    listen: (Router) -> Unit,
): String? = synchronized(gate) {
    if (running != null) {
        Log.w(tag, "Session already up")
        return@synchronized null
    }
    val created = newRouter(tag, protect, bind)
    if (!raising(created, ticket) { listen(created) }) return@synchronized null
    created.proxyAddress()
}
