package io.verqis.client.flutter

import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.verqis.client.awg.StrategySearch
import io.verqis.client.util.Log
import io.verqis.client.util.UnderlyingNetwork
import io.verqis.client.flutter.pigeon.DpiProbeHostApi

private const val TAG = "DpiProbePlugin"
private const val ERROR_PROBE = "probe_failed"

/**
 * Not in the VPN service: it asks what the network does to a handshake, so it needs neither the
 * VPN permission nor a session, and under one it measures the network beneath the tunnel.
 */
class DpiProbePlugin(
    /** The engine's, shared with the other plugins that ask after it. */
    private val network: UnderlyingNetwork,
) : FlutterPlugin, DpiProbeHostApi {

    private var underlying: UnderlyingNetwork? = null

    /** Replaced on every attach. A begin that finds it changed ends the run it has just made. */
    @Volatile
    private var attachment: Any? = null

    private val search = StrategySearch(
        underlying = { underlying?.network },
        attached = { handle -> underlying?.attached(handle) },
        log = { message -> Log.i(TAG, message) }
    )

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        DpiProbeHostApi.setUp(binding.binaryMessenger, this)
        underlying = watched(network, TAG)
        attachment = Any()
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        DpiProbeHostApi.setUp(binding.binaryMessenger, null)
        // First: a begin that still saw it has registered its run by now, and stop ends that run.
        attachment = null
        search.stop()
        underlying?.unbind()
        underlying = null
    }

    override fun pinNetwork(): Long? = search.pin()

    // The engine loads on the first search, which is not for the platform thread.
    override suspend fun begin(network: Long, budgetMillis: Long): Long =
        offThePlatformThread(ERROR_PROBE, TAG) { attachedRun { search.begin(network, budgetMillis.toInt()) } }

    private fun attachedRun(begin: () -> Long): Long {
        val asked = attachment ?: throw IllegalStateException("The search was asked for after detaching")
        val run = begin()
        if (attachment !== asked) {
            search.end(run)
            throw IllegalStateException("The plugin detached while the search began")
        }
        return run
    }

    override suspend fun probe(
        run: Long,
        name: String,
        candidates: String,
        timeoutMillis: Long,
        firstOnly: Boolean,
        budgetMillis: Long
    ): String = offThePlatformThread(ERROR_PROBE, TAG) {
        search.run(run, name, candidates, timeoutMillis.toInt(), firstOnly, budgetMillis.toInt())
    }

    override suspend fun probeQuic(run: Long, name: String, timeoutMillis: Long): String =
        offThePlatformThread(ERROR_PROBE, TAG) { search.quic(run, name, timeoutMillis.toInt()) }

    // A run of its own, so that detaching ends the check as it ends a search.
    override suspend fun checkTelegram(network: Long, endpoints: String): String =
        offThePlatformThread(ERROR_PROBE, TAG) {
            val run = attachedRun { search.beginTelegram(network) }
            try {
                search.telegram(run, endpoints)
            } finally {
                search.end(run)
            }
        }

    // A call of the run in flight answers at once with what it measured.
    override fun end(run: Long) = search.end(run)
}
