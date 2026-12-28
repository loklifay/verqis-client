package io.verqis.client.awg

import io.verqis.client.util.Log
import io.verqis.client.protocol.TunnelStatistics
import io.verqis.client.engines.awgrouter.Router
import io.verqis.client.engines.awgrouter.Sample

/**
 * The part of a [Sample] the classifier and the branch past the tunnel fill alike in a session
 * with a server and one without. Tunnel, channel and proxy fields stay with their mode.
 */
internal fun Sample.pastTheTunnel(): TunnelStatistics = TunnelStatistics(
    bypassRxBytes = directReceivedBytes,
    bypassTxBytes = directSentBytes,
    nameSource = nameSource,
    slowFlows = slowFlows,
    unnamedFlows = unnamedFlows,
    crowdedFlows = crowdedFlows,
    unsolicitedFlows = unsolicitedFlows,
    unopenedFlows = unopenedFlows,
    resetFlows = resetFlows,
    silentFlows = silentFlows,
    frozenFlows = frozenFlows,
    injectedFlows = injectedFlows,
    resolverQueries = resolverQueries,
    resolverBypassed = resolverBypassed,
    resolverFailed = resolverFailed,
    resolverSpare = resolverSpare,
    resolverServerFailures = resolverServerFailures,
    resolverRefusals = resolverRefusals,
    dpiTreated = dpiTreated,
    dpiShort = dpiShort,
    dpiLastShort = dpiLastShort,
    dpiStages = dpiStages,
    stalledNames = stalledNames
)

internal fun Router.recentNameList(): List<String>? =
    try {
        recentNames().split('\n').filter { it.isNotEmpty() }
    } catch (e: Exception) {
        null
    }

/** Process-wide in the router, so a router not started yet takes it for the session it raises. */
internal fun Router.followOrLog(tag: String, connected: String) {
    try {
        setConnectedNetworks(connected)
    } catch (e: Exception) {
        Log.w(tag, "The router did not take the connected networks: ${e.message}")
    }
}

internal fun Router.refreshReachOrLog(tag: String) {
    try {
        refreshReach()
    } catch (e: Exception) {
        Log.w(tag, "Refreshing the bypass reading failed: ${e.message}")
    }
}
