package io.verqis.client.awg

import io.verqis.client.engines.awgrouter.Awgrouter
import io.verqis.client.engines.awgrouter.MeteredBudget
import io.verqis.client.engines.awgrouter.Owner
import io.verqis.client.engines.awgrouter.Router
import io.verqis.client.protocol.FlowAdmission
import io.verqis.client.protocol.FlowOwnerGuard
import io.verqis.client.protocol.TunnelStatistics
import io.verqis.client.wireguard.RaisedHop

/**
 * What the router counted, how many links carry the session, and of the second: the device's
 * network handle (0 for none) and the family it found no route to (0 while it sends), read together.
 */
internal class RouterSample(
    val statistics: TunnelStatistics,
    val noPathTo: Int,
    val channels: Int,
    val secondChannel: Long,
)

/** The router's calls the engine makes, apart so the engine runs against a fake. Failures are exceptions. */
internal interface RouterLink {
    fun setOwner(owner: Owner)
    fun setMeteredBudget(budget: MeteredBudget)
    fun setConnectedNetworks(text: String)
    /** The resolvers of the network under the tunnel, again on each change of it. */
    fun setNetworkResolvers(text: String)
    /** The servers the next start goes through, the first to be reached first. Empty goes straight. */
    fun setEntries(hops: List<RaisedHop>)
    fun setEntryDoor(address: String, user: String, password: String)
    fun start(
        descriptor: Int,
        mtu: Int,
        addresses: String,
        configuration: String,
        policy: String,
        resolverAddresses: String,
        resolverUpstream: String,
        extraChannels: Int,
    )
    fun startProxy(
        listen: String,
        user: String,
        password: String,
        mtu: Int,
        addresses: String,
        configuration: String,
        policy: String,
        resolverUpstream: String,
    )
    fun proxyPortRefused(): Boolean
    fun proxyAddress(): String
    fun proxyClients(): Long
    fun admitProxyGuest(id: String, user: String, password: String, until: Long, localNetwork: Boolean)
    fun revokeProxyGuest(id: String): Boolean
    fun stop()
    fun stopMeasuring()
    fun wake()
    fun raiseAgain()
    fun refreshReach()
    fun sample(): RouterSample
    fun lastHandshakeSeconds(): Long
    fun setPortHopping(from: Int, to: Int, minPeriod: Int, maxPeriod: Int, settleFor: Int)
    fun useChannel(channel: Long, metered: Boolean, meteredCeiling: Long)
    fun channels(): Int
    fun setTrafficCover(mode: String, minSize: Int, maxSize: Int, minPeriod: Int, maxPeriod: Int, quietFor: Int, targets: String)
    fun setPostQuantum(address: String, port: Int)
    fun measureMtuAmong(targets: String): Int
    fun explainRoute(name: String, addresses: String): String
    fun recentNames(): String

    /** A site moved into the tunnel leaves past it again, null for every one. */
    fun forgetAutoBypass(name: String?)
    fun resolverAnswers(address: String, timeoutMillis: Int): Boolean
    fun checkResolver(address: String, transport: String, timeoutMillis: Int): String
    fun lookupInTunnel(name: String, resolver: String, timeoutMillis: Int): String
    fun setPolicy(policy: String): Boolean
}

internal class GoRouter(private val router: Router) : RouterLink {
    override fun setOwner(owner: Owner) = router.setOwner(owner)
    override fun setMeteredBudget(budget: MeteredBudget) = router.setMeteredBudget(budget)
    override fun setConnectedNetworks(text: String) = router.setConnectedNetworks(text)
    override fun setNetworkResolvers(text: String) = router.setNetworkResolvers(text)
    override fun setEntries(hops: List<RaisedHop>) {
        router.clearEntries()
        hops.forEach { router.addEntry(it.configuration, it.addresses, it.mtu, it.stay) }
    }

    override fun setEntryDoor(address: String, user: String, password: String) = router.setEntryDoor(address, user, password)
    override fun start(
        descriptor: Int,
        mtu: Int,
        addresses: String,
        configuration: String,
        policy: String,
        resolverAddresses: String,
        resolverUpstream: String,
        extraChannels: Int,
    ) = router.start(descriptor, mtu, addresses, configuration, policy, resolverAddresses, resolverUpstream, extraChannels)
    override fun startProxy(
        listen: String,
        user: String,
        password: String,
        mtu: Int,
        addresses: String,
        configuration: String,
        policy: String,
        resolverUpstream: String,
    ) = router.startProxy(listen, user, password, mtu, addresses, configuration, policy, resolverUpstream)
    override fun proxyPortRefused(): Boolean = router.proxyPortRefused()
    override fun proxyAddress(): String = router.proxyAddress()
    override fun proxyClients(): Long = router.proxyClients()
    override fun admitProxyGuest(id: String, user: String, password: String, until: Long, localNetwork: Boolean) =
        router.admitProxyGuest(id, user, password, until, localNetwork)
    override fun revokeProxyGuest(id: String): Boolean = router.revokeProxyGuest(id)
    override fun stop() = router.stop()
    override fun stopMeasuring() = router.stopMeasuring()
    override fun wake() = router.wake()
    override fun raiseAgain() = router.raiseAgain()
    override fun refreshReach() = router.refreshReach()
    override fun lastHandshakeSeconds(): Long = router.lastHandshakeSeconds()
    override fun setPortHopping(from: Int, to: Int, minPeriod: Int, maxPeriod: Int, settleFor: Int) =
        router.setPortHopping(from, to, minPeriod, maxPeriod, settleFor)
    override fun useChannel(channel: Long, metered: Boolean, meteredCeiling: Long) =
        router.useChannel(channel, metered, meteredCeiling)
    override fun channels(): Int = router.channels()
    override fun setTrafficCover(
        mode: String,
        minSize: Int,
        maxSize: Int,
        minPeriod: Int,
        maxPeriod: Int,
        quietFor: Int,
        targets: String,
    ) = router.setTrafficCover(mode, minSize, maxSize, minPeriod, maxPeriod, quietFor, targets)
    override fun setPostQuantum(address: String, port: Int) = router.setPostQuantum(address, port)
    override fun measureMtuAmong(targets: String): Int = router.measureMtuAmong(targets)
    override fun explainRoute(name: String, addresses: String): String = router.explainRoute(name, addresses)
    override fun recentNames(): String = router.recentNames()

    override fun forgetAutoBypass(name: String?) =
        if (name == null) router.forgetAutoBypass() else router.forgetAutoBypassName(name)
    override fun resolverAnswers(address: String, timeoutMillis: Int): Boolean = router.resolverAnswers(address, timeoutMillis)
    override fun checkResolver(address: String, transport: String, timeoutMillis: Int): String =
        router.checkResolver(address, transport, timeoutMillis)
    override fun lookupInTunnel(name: String, resolver: String, timeoutMillis: Int): String =
        router.lookupInTunnel(name, resolver, timeoutMillis)
    override fun setPolicy(policy: String): Boolean = router.setPolicy(policy)

    override fun sample(): RouterSample {
        val sample = router.sample()
        val statistics = sample.pastTheTunnel().copy(
            rxBytes = sample.tunnelReceivedBytes,
            txBytes = sample.tunnelSentBytes,
            deliveredBytes = sample.tunnelOfferedBytes,
            answerWindowSeconds = sample.answerWithinSeconds,
            lastHandshakeSeconds = sample.lastHandshakeSeconds,
            hopPort = sample.hopPort,
            hops = sample.hops,
            hopReverts = sample.hopReverts,
            hopRejected = sample.hopRejected,
            coverBytes = sample.coverBytes,
            coverAnswering = sample.coverAnswering,
            postQuantum = sample.postQuantum,
            primaryChannelSentBytes = sample.primaryChannelSentBytes,
            primaryChannelReceivedBytes = sample.primaryChannelReceivedBytes,
            secondChannelSentBytes = sample.secondChannelSentBytes,
            secondChannelReceivedBytes = sample.secondChannelReceivedBytes,
            secondChannelFailures = sample.secondChannelFailures,
            secondChannelLastReceivedMillis = sample.secondChannelLastReceivedUnixMillis,
            meteredSecondChannelBytes = sample.secondChannelMeteredBytes,
            channelRebuilds = sample.channelRebuilds,
            brokenChannels = sample.brokenChannels,
        )
        return RouterSample(statistics, sample.secondChannelNoPathTo, sample.channels, sample.secondChannel)
    }
}

/** The router's `Owner`, answered by the session's guard. */
internal class GuardOwner(private val guard: FlowOwnerGuard) : Owner {
    override fun admit(
        network: String,
        sourceIP: String,
        sourcePort: Long,
        targetIP: String,
        targetPort: Long,
        local: Boolean,
    ): Long = when (guard.admit(network, sourceIP, sourcePort, targetIP, targetPort, local)) {
        FlowAdmission.REFUSED -> Awgrouter.OwnerRefused
        FlowAdmission.ADMITTED -> Awgrouter.OwnerAdmitted
        FlowAdmission.ADMITTED_LOCALLY -> Awgrouter.OwnerAdmittedLocally
    }

    override fun strict(): Boolean = guard.strict
}
