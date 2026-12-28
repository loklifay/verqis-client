package io.verqis.client.protocol

import android.content.Context
import android.content.pm.PackageManager
import android.net.Network
import android.os.ParcelFileDescriptor
import io.verqis.client.util.NetworkFingerprint
import io.verqis.client.util.RouteStep
import io.verqis.client.util.Subnet
import java.net.InetAddress
import java.util.concurrent.CountDownLatch
import org.json.JSONObject

internal const val OWN_PACKAGE = "io.verqis.client"

internal fun subnet(text: String): Subnet = Subnet.parse(text)

internal fun included(vararg texts: String) = texts.map { RouteStep(subnet(it), include = true) }

internal fun excluded(vararg texts: String) = texts.map { RouteStep(subnet(it), include = false) }

/** Records what an interface was given, [installed] null takes every package. */
internal class RecordingBuilder(
    private val installed: Set<String>? = null,
    private val established: () -> ParcelFileDescriptor? = { null }
) : InterfaceBuilder {
    var sessionName: String? = null
    val addresses = mutableListOf<Subnet>()
    val resolvers = mutableListOf<InetAddress>()
    val routes = mutableListOf<Subnet>()
    val exclusions = mutableListOf<Subnet>()
    val allowed = mutableListOf<String>()
    val disallowed = mutableListOf<String>()
    val families = mutableListOf<Int>()
    var mtu: Int? = null
    var blocking: Boolean? = null
    val underlying = mutableListOf<Array<Network>?>()
    var metered: Boolean? = null

    override fun setSession(name: String) {
        sessionName = name
    }

    override fun addAddress(address: InetAddress, prefix: Int) {
        addresses += Subnet.of(address, prefix)
    }

    override fun addDnsServer(address: InetAddress) {
        resolvers += address
    }

    override fun addRoute(address: InetAddress, prefix: Int) {
        routes += Subnet.of(address, prefix)
    }

    override fun excludeRoute(address: InetAddress, prefix: Int) {
        exclusions += Subnet.of(address, prefix)
    }

    override fun addAllowedApplication(packageName: String) {
        requireInstalled(packageName)
        allowed += packageName
    }

    override fun addDisallowedApplication(packageName: String) {
        requireInstalled(packageName)
        disallowed += packageName
    }

    private fun requireInstalled(packageName: String) {
        if (installed != null && packageName !in installed) throw PackageManager.NameNotFoundException(packageName)
    }

    override fun setMtu(mtu: Int) {
        this.mtu = mtu
    }

    override fun allowFamily(family: Int) {
        families += family
    }

    override fun setBlocking(blocking: Boolean) {
        this.blocking = blocking
    }

    override fun setUnderlyingNetworks(networks: Array<Network>?) {
        underlying += networks
    }

    override fun setMetered(metered: Boolean) {
        this.metered = metered
    }

    override fun establish(): ParcelFileDescriptor? = established()
}

/** Lookups that answer from maps and remember who was asked. */
internal class FakeLookup(
    private val onNetwork: List<InetAddress> = emptyList(),
    private val bySystem: List<InetAddress> = emptyList(),
    private val carriesIpv4: Boolean? = null
) : NameLookup {
    val asked = mutableListOf<String>()

    override fun onNetwork(network: Network, host: String): List<InetAddress> {
        asked += "network"
        return onNetwork
    }

    override fun bySystem(host: String): List<InetAddress> {
        asked += "system"
        return bySystem
    }

    override fun carriesIpv4(context: Context, network: Network): Boolean? = carriesIpv4
}

/**
 * An engine with no native library, for the base's rules and the service's tests: it takes every
 * call through the base's own members and remembers what each was given.
 */
internal class FakeEngine : TunnelEngine() {
    var initializations = 0
    var connectedChanges = 0
    var resolvers: List<InetAddress> = emptyList()
    var resolversSeenAtStart: List<InetAddress>? = null
    var movedOverride: Boolean? = null
    var bytes = 0L

    /** What a live change answers, null keeps the engine without one. */
    var liveAnswer: Boolean? = null
    val liveConfigs = mutableListOf<JSONObject>()
    val rebuilds = mutableListOf<InterfaceBuilder>()
    val restartProtections = mutableListOf<(Int) -> Boolean>()
    var running: JSONObject? = null
    val askedRoutes = mutableListOf<List<InetAddress>>()
    val askedResolvers = mutableListOf<InetAddress>()
    val askedReach = mutableListOf<Int>()
    val underlayNetworks = mutableListOf<NetworkFingerprint?>()

    /** Called with the descriptor the engine binds, as its router would on its own. */
    fun bindAsRouter(descriptor: Int, channel: Long): Boolean = inputs.bindToSecondChannel(descriptor, channel)

    val cell: SessionState get() = state

    override fun onInitialize(context: Context) {
        initializations++
    }

    override fun sample() =
        TunnelStatistics(rxBytes = bytes, channels = 1, interfaceMtu = interfaceMtu, soleInterfaceMtu = soleInterfaceMtu)

    override suspend fun startTunnel(config: JSONObject, builder: InterfaceBuilder, protect: (Int) -> Boolean) {
        resolversSeenAtStart = inputs.underlayResolvers
        running = config
        up()
    }

    override fun stop() {
        running = null
        state.set(TunnelState.DISCONNECTED)
    }

    override suspend fun restartTunnel(builder: InterfaceBuilder, protect: (Int) -> Boolean) {
        if (running == null) throw SessionException("No config kept")
        restartProtections += protect
    }

    override suspend fun restartProxy(protect: (Int) -> Boolean) {
        if (running == null) throw SessionException("No config kept")
        restartProtections += protect
    }

    override suspend fun rebuildInterface(builder: InterfaceBuilder, protect: (Int) -> Boolean): Boolean {
        if (running == null) return false
        rebuilds += builder
        return true
    }

    override suspend fun applyConfig(config: JSONObject, builders: () -> InterfaceBuilder, protect: (Int) -> Boolean): LiveAnswer {
        val answer = liveAnswer ?: return LiveAnswer.UNKNOWN
        if (running == null) return LiveAnswer.UNKNOWN
        liveConfigs += config
        if (answer) running = config
        return LiveAnswer(answer)
    }

    override fun takesSecondChannel(config: JSONObject): Boolean = config.optString("dualPath", "off") != "off"

    override fun explainRouteOf(name: String, addresses: List<InetAddress>): String {
        askedRoutes += addresses
        return "{}"
    }

    var apps: AppSession? = null

    override fun appSession(): AppSession? = apps

    override fun resolverAnswersAt(resolver: InetAddress, datagram: Boolean): Boolean {
        askedResolvers += resolver
        return true
    }

    override fun resolverCheckedAt(resolver: InetAddress, transport: String): String {
        askedResolvers += resolver
        return "{}"
    }

    override fun askedThroughTunnel(name: String, resolver: InetAddress): String {
        askedResolvers += resolver
        return "{\"answers\":[]}"
    }

    override fun answeredWithin(timeoutMillis: Int): Boolean {
        askedReach += timeoutMillis
        return true
    }

    override fun underlayNetworkIs(fingerprint: NetworkFingerprint?) {
        underlayNetworks += fingerprint
    }

    fun up(): Boolean = announceUp()

    fun fail(message: String, code: ErrorCode) = reportError(message, code)

    override val ownResolvers: List<InetAddress> get() = resolvers

    override fun connectedNetworksChanged() {
        connectedChanges++
    }

    override fun localNetworksMoved(): Boolean = movedOverride ?: super.localNetworksMoved()

    /** A measurement that blocks until [stopMeasuring] or [release]. */
    val measuring = CountDownLatch(1)
    val measured = CountDownLatch(1)
    var stopsAsked = 0

    fun release() = measured.countDown()

    override suspend fun pathNarrowerThanInterface(): Int = stoppable(::stopMeasuring) {
        measuring.countDown()
        measured.await()
        if (stopsAsked > 0) 0 else 1300
    }

    override fun stopMeasuring() {
        stopsAsked++
        measured.countDown()
    }
}

/** Every field set, as the fixture Dart reads holds them. */
internal val FULL_STATISTICS = TunnelStatistics(
    rxBytes = 4096,
    txBytes = 2048,
    bypassRxBytes = 512,
    bypassTxBytes = 256,
    selectorRxBytes = 1536,
    selectorTxBytes = 768,
    lastHandshakeSeconds = 1756400000,
    nameSource = "resolver",
    autoBypassNames = "blocked.example\nalso.example",
    stalledNames = "stalled.example",
    slowFlows = 81,
    unnamedFlows = 3,
    crowdedFlows = 2,
    unsolicitedFlows = 4,
    unopenedFlows = 6,
    resetFlows = 5,
    silentFlows = 9,
    frozenFlows = 2,
    injectedFlows = 1,
    hopPort = 20043,
    hops = 7,
    hopReverts = 1,
    hopRejected = 2,
    channels = 2,
    secondChannelMetered = true,
    primaryChannelSentBytes = 1024,
    primaryChannelReceivedBytes = 768,
    secondChannelSentBytes = 1024,
    secondChannelReceivedBytes = 512,
    secondChannelFailures = 3,
    secondChannelLastReceivedMillis = 1756400000123,
    channelRebuilds = 4,
    brokenChannels = 1,
    secondChannel = "tooSmall",
    secondChannelHeldMillis = 95000,
    interfaceMtu = 1220,
    soleInterfaceMtu = 1420,
    coverBytes = 65536,
    coverAnswering = 1,
    postQuantum = 2,
    resolverQueries = 412,
    resolverBypassed = 5,
    resolverFailed = 3,
    resolverSpare = 17,
    resolverServerFailures = 2,
    resolverRefusals = 4,
    dpiTreated = 9,
    dpiShort = 3,
    dpiLastShort = "segment",
    dpiStages = "[{\"engine\":\"router\",\"path\":\"4t\",\"mark\":\"a1b2c3d4e5f6\",\"decided\":12,\"treated\":11," +
        "\"short\":{\"segment\":1},\"answered\":9,\"silent\":1,\"frozen\":1}]",
    strictSplit = "unsupported",
    appBlock = "active",
    appBlockRefused = "{\"com.example.game\":312}",
    strictSplitRefused = 7,
    sampledAtMillis = 734400125
)
