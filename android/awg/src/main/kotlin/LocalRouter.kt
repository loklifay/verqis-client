package io.verqis.client.awg

import android.content.Context
import io.verqis.client.awg.NetworkRungs
import io.verqis.client.awg.followOrLog
import io.verqis.client.awg.newRouter
import io.verqis.client.awg.pastTheTunnel
import io.verqis.client.awg.policyOf
import io.verqis.client.awg.raiseListener
import io.verqis.client.awg.recentNameList
import io.verqis.client.awg.refreshReachOrLog
import io.verqis.client.awg.resolverAddressesFor
import io.verqis.client.awg.wireList
import io.verqis.client.protocol.EngineSession
import io.verqis.client.protocol.FollowedNetworks
import io.verqis.client.protocol.InterfaceBuilder
import io.verqis.client.protocol.InterfaceSpec
import io.verqis.client.protocol.ProxyProfile
import io.verqis.client.protocol.SessionException
import io.verqis.client.protocol.TunnelEngine
import io.verqis.client.protocol.TunnelState
import io.verqis.client.protocol.TunnelStatistics
import io.verqis.client.protocol.appsFrom
import io.verqis.client.protocol.globalRoutes
import io.verqis.client.protocol.parsedField
import io.verqis.client.protocol.resolversFrom
import io.verqis.client.protocol.sitesFrom
import io.verqis.client.util.NetworkFingerprint
import io.verqis.client.util.canonicalText
import io.verqis.client.xray.EngineProcess
import java.net.InetAddress
import io.verqis.client.engines.awgrouter.Router
import io.verqis.client.util.Log
import io.verqis.client.util.Subnet
import io.verqis.client.util.optionalString
import org.json.JSONObject

private const val TAG = "LocalRouter"

/**
 * RFC 2544 measurement space and a ULA, routed nowhere. The stack behind the descriptor answers
 * every flow first, and the session's resolver sits in the same range.
 */
private const val LOCAL_ADDRESS_V4 = "198.18.0.1/32"
private const val LOCAL_ADDRESS_V6 = "fd00:198:18::1/128"

private const val LOCAL_CONFIG_DATA = "local_config_data"

/**
 * No server: every flow takes the bypass branch, so the DPI bypass works for somebody without
 * a server. A policy pointing anything into a tunnel fails the start in the router.
 */
class LocalRouter : TunnelEngine() {

    private val engine = EngineSession<Router> { it.stop() }
    private val gate get() = engine.gate
    private val router: Router? get() = engine.running

    @Volatile
    private var started: InterfaceSpec? = null

    @Volatile
    private var policy = RouterPolicy("{}", needsResolver = false)

    /** Null for a session with an interface: set only by [startProxy]. */
    @Volatile
    private var proxyProfile: ProxyProfile? = null

    /** Read off the config, not the interface: every flow of a session without a server leaves past it. */
    @Volatile
    private var followed: FollowedNetworks? = null

    @Volatile
    private var rungs = NetworkRungs.of(JSONObject())

    @Volatile
    private var answering: List<InetAddress> = emptyList()

    override val ownResolvers: List<InetAddress>
        get() = answering

    /** No tunnel counters or handshake: a zero there would read as a session carrying nothing. */
    override fun sample(): TunnelStatistics {
        val running = router ?: return TunnelStatistics.EMPTY
        // A proxy session never touches the descriptor, so the demultiplexer counts nothing.
        if (listening.isNotEmpty()) {
            return TunnelStatistics(bypassRxBytes = running.proxyReceived(), bypassTxBytes = running.proxySent())
        }
        val sample = running.sample()
        return sample.pastTheTunnel().copy(
            autoBypassNames = sample.autoBypassNames,
            interfaceMtu = interfaceMtu,
            soleInterfaceMtu = soleInterfaceMtu
        )
    }

    override fun forgetBypassName(name: String?) = synchronized(gate) {
        if (name == null) router?.forgetAutoBypass() else router?.forgetAutoBypassName(name)
        rungs.forget(name)
        policy = policy.withoutAutoName(name)
    }

    override fun underlayNetworkIs(fingerprint: NetworkFingerprint?) {
        val running = router ?: return
        val names = rungs.moveTo(fingerprint,running.sample().autoBypassNames) ?: return
        try {
            running.adoptAutoBypass(names)
        } catch (e: Exception) {
            Log.w(TAG, "The rungs of this network were not adopted: ${e.javaClass.simpleName}")
        }
    }

    override fun explainRouteOf(name: String, addresses: List<InetAddress>): String? =
        router?.explainRoute(name, addresses.joinToString(",") { it.canonicalText() })

    override fun onInitialize(context: Context) {
        EngineProcess.load(context)
    }

    @Volatile
    private var listening: String = ""

    override val proxyAddress: String get() = listening

    override val proxyClients: Int get() = router?.proxyClients()?.toInt() ?: -1

    override fun recentNames(): List<String>? = router?.recentNameList()

    override fun refreshBypassReach() {
        router?.refreshReachOrLog(TAG)
    }

    override fun connectedNetworksChanged() {
        router?.followOrLog(TAG, connectedNetworksText(followed))
    }

    /** The bypass for one browser rather than the device: every flow at the port leaves directly. */
    override suspend fun startProxy(config: JSONObject, protect: (Int) -> Boolean) =
        startWith(config, { inputs.proxyProfile(it) }) { ticket, local, policy, profile ->
            startListener(ticket, profile, local, policy, protect)
        }

    /**
     * Reads [config] once for either form of the session and records it once [raise] has raised it.
     * The networks and the rungs go in first, since the engine reads them as it starts.
     */
    private inline fun <P : ProxyProfile?> startWith(
        config: JSONObject,
        profileOf: (JSONObject) -> P,
        raise: (ticket: Int, local: InterfaceSpec, policy: RouterPolicy, profile: P) -> Boolean
    ) {
        val ticket = engine.ticket()
        val local = parseConfig(config)
        val read = policyOf(context, config, tunnelled = false)
        val profile = profileOf(config)
        synchronized(gate) {
            followed = FollowedNetworks.of(config)
            rungs = NetworkRungs.of(config)
            if (!raise(ticket, local, read, profile)) return
            started = local
            policy = read
            proxyProfile = profile
        }
    }

    override suspend fun restartProxy(protect: (Int) -> Boolean) {
        val ticket = engine.ticket()
        val config = started ?: throw SessionException("Reconnect config is empty")
        val profile = proxyProfile ?: throw SessionException("Reconnect proxy profile is empty")
        synchronized(gate) {
            turnOff()
            rungs.restart()
            startListener(ticket, profile, config, policy, protect)
        }
    }

    private fun startListener(
        ticket: Int,
        profile: ProxyProfile,
        config: InterfaceSpec,
        policy: RouterPolicy,
        protect: (Int) -> Boolean
    ): Boolean = synchronized(gate) {
        listening = engine.raiseListener(TAG, ticket, protect, { _, _ -> false }) {
            it.followOrLog(TAG, connectedNetworksText(followed))
            it.startProxy(
                profile.address,
                profile.user,
                profile.password,
                chooseMtuWithoutInterface(config),
                "",
                "",
                policy.document,
                config.resolvers.wireList()
            )
        } ?: return@synchronized false
        announceUp()
        true
    }

    override suspend fun startTunnel(config: JSONObject, builder: InterfaceBuilder, protect: (Int) -> Boolean) =
        startWith(config, { null }) { ticket, local, policy, _ ->
            start(ticket, local, policy, builder, protect)
        }

    override fun stop() {
        listening = ""
        if (!engine.stop()) Log.w(TAG, "Session already down")
        state.set(TunnelState.DISCONNECTED)
    }

    override suspend fun restartTunnel(builder: InterfaceBuilder, protect: (Int) -> Boolean) {
        val ticket = engine.ticket()
        val config = started ?: throw SessionException("Reconnect config is empty")
        rungs.restart()
        synchronized(gate) { start(ticket, config, policy, builder, protect, stopExistingVpn = true) }
    }

    private fun parseConfig(config: JSONObject): InterfaceSpec =
        InterfaceSpec.Builder(blocking = true, mtu = 0)
            .addAddress(Subnet.parse(LOCAL_ADDRESS_V4))
            .addAddress(Subnet.parse(LOCAL_ADDRESS_V6))
            .resolversFrom(config)
            .globalRoutes()
            .sitesFrom(config, sitesForbidden = false)
            .appsFrom(config, context.packageName)
            .apply {
                config.optJSONObject(LOCAL_CONFIG_DATA)
                    ?.optionalString("mtu")
                    ?.let { mtu = parsedField("$LOCAL_CONFIG_DATA.mtu") { it.trim().toInt() } }
            }
            .build()

    /** Up once the router takes the descriptor: there is no far end to wait for. */
    private fun start(
        ticket: Int,
        config: InterfaceSpec,
        policy: RouterPolicy,
        builder: InterfaceBuilder,
        protect: (Int) -> Boolean,
        stopExistingVpn: Boolean = false
    ): Boolean = synchronized(gate) {
        if (!stopExistingVpn && router != null) {
            Log.w(TAG, "Session already up")
            return@synchronized false
        }

        answering = resolverAddressesFor(config, policy)
        configure(builder, config)
        val created = newRouter(TAG, protect) { _, _ -> false }
        created.followOrLog(TAG, connectedNetworksText(followed))

        val raised = engine.raising(created, ticket) {
            handOff(
                builder,
                failurePrefix = "Local session creation error",
                beforeHandoff = { if (stopExistingVpn) turnOff() }
            ) { descriptor ->
                created.startDirect(
                    descriptor,
                    interfaceMtu,
                    policy.document,
                    answering.wireList(),
                    config.resolvers.wireList()
                )
            }
        }
        if (raised) announceUp()
        raised
    }

    private fun turnOff() {
        listening = ""
        engine.lower()
    }
}
