package io.verqis.client.xray

import io.verqis.client.engines.libXray.DialerController
import io.verqis.client.protocol.RaiseException

/**
 * The core's socket controllers of one process. The bindings keep their controllers in a list that
 * only grows, and the core refuses a new one once it has run, so the controllers are registered
 * once and each session only replaces the protection they call.
 */
internal class ProtectionRegistry(private val core: () -> XrayCore) {

    @Volatile
    private var current: ((Int) -> Boolean)? = null

    private var dialerRegistered = false
    private var listenerRegistered = false

    private val controller = DialerController { descriptor -> protect(descriptor.toInt()) }

    /** Unprotected where no session gave a protection. */
    fun protect(descriptor: Int): Boolean = current?.invoke(descriptor) ?: false

    /** Makes [protect] the process's, and registers the controllers where this process has not yet. */
    @Synchronized
    fun install(protect: (Int) -> Boolean) {
        current = protect
        register()
    }

    /** Keeps the protection there is, for a core started again within one session. */
    @Synchronized
    fun register() {
        if (!dialerRegistered) {
            refusal(core().registerDialerController(controller))
            dialerRegistered = true
        }
        if (!listenerRegistered) {
            refusal(core().registerListenerController(controller))
            listenerRegistered = true
        }
    }

    private fun refusal(error: String) {
        if (error.isNotEmpty()) throw RaiseException("The core refused the socket protection")
    }
}

/**
 * The protection every XRay core of this process dials and listens through: the session's own, an
 * entry of a chain in the AmneziaWG process, and the probes a running session's process makes.
 */
object XrayProtection {
    internal val registry = ProtectionRegistry { LibXrayCore }

    /**
     * Makes [protect] the one the process's cores call, registering the controllers on the first
     * call. Before the first core of the process starts. Fails with a raise failure.
     */
    fun install(protect: (Int) -> Boolean) = registry.install(protect)

    fun protect(descriptor: Int): Boolean = registry.protect(descriptor)
}
