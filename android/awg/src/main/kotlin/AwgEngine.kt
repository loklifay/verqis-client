package io.verqis.client.awg

import android.content.Context
import io.verqis.client.engines.awgrouter.MeteredBudget
import io.verqis.client.protocol.AppBlockState
import io.verqis.client.protocol.AppSession
import io.verqis.client.protocol.EngineSession
import io.verqis.client.protocol.ErrorCode
import io.verqis.client.protocol.FailureStage
import io.verqis.client.protocol.FirstHop
import io.verqis.client.protocol.FlowOwnerGuard
import io.verqis.client.protocol.HopBand
import io.verqis.client.protocol.IPV6_MINIMUM_MTU
import io.verqis.client.protocol.InterfaceBuilder
import io.verqis.client.protocol.LiveAnswer
import io.verqis.client.protocol.LiveChange
import io.verqis.client.protocol.LiveRefusal
import io.verqis.client.protocol.LiveWait
import io.verqis.client.protocol.PortBusyException
import io.verqis.client.protocol.ProxyGuest
import io.verqis.client.protocol.ProxyProfile
import io.verqis.client.protocol.RESOLVER_PROBE_TIMEOUT_MS
import io.verqis.client.protocol.RaiseException
import io.verqis.client.protocol.SessionException
import io.verqis.client.protocol.SessionStep
import io.verqis.client.protocol.StrictSplitState
import io.verqis.client.protocol.TrafficCover
import io.verqis.client.protocol.TunnelEngine
import io.verqis.client.protocol.TunnelState
import io.verqis.client.protocol.TunnelStatistics
import io.verqis.client.protocol.raising
import io.verqis.client.protocol.withRefusals
import io.verqis.client.util.Log
import io.verqis.client.util.NO_METERED_CEILING
import io.verqis.client.util.canonicalText
import io.verqis.client.util.dialableText
import io.verqis.client.wireguard.AnsweringAddress
import io.verqis.client.wireguard.ClientEntry
import io.verqis.client.wireguard.EntryChain
import io.verqis.client.wireguard.RaisedHop
import io.verqis.client.wireguard.raisedAt
import io.verqis.client.wireguard.WireGuardConfig
import io.verqis.client.wireguard.WireGuardFamily
import io.verqis.client.xray.EngineProcess
import io.verqis.client.xray.entryDocumentAt
import java.net.InetAddress
import java.net.UnknownHostException
import kotlin.coroutines.cancellation.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONObject

private const val TAG = "AwgEngine"

/** WireGuard's `REKEY_ATTEMPT_TIME`: a peer that has not answered by then is not going to. */
private const val HANDSHAKE_TIMEOUT_MS = 90_000L
private const val HANDSHAKE_FAST_FOR_MS = 10_000L
private const val HANDSHAKE_FAST_STEP_MS = 1_000L
private const val HANDSHAKE_SLOW_STEP_MS = 5_000L

/** The waits before each new try of a second channel the router refused. */
private val CHANNEL_RETRY_SECONDS = listOf(1L, 2L, 4L, 8L, 16L, 30L)

/** The server data of both families: another of either is another server. */
private val SERVER_DATA_KEYS = WireGuardFamily.entries.map { it.dataKey }

/** How long to wait before asking the router about the handshake again, [elapsedMillis] into the wait. */
internal fun handshakeStep(elapsedMillis: Long): Long =
    if (elapsedMillis < HANDSHAKE_FAST_FOR_MS) HANDSHAKE_FAST_STEP_MS else HANDSHAKE_SLOW_STEP_MS

/**
 * The headless XRay core of a chain's first hop, which this process runs and the router reaches
 * through a door on loopback. Implemented by the chain entry beside the engines.
 */
interface XrayDoor {
    /**
     * Raises the core on [document], through the servers [beneath] it where there are any, the sockets that
     * leave the device kept out of the tunnel by [protect]. Throws on failure.
     */
    fun open(document: String, beneath: List<RaisedHop>, protect: (Int) -> Boolean)

    fun close()
}

/**
 * The chain the session goes through, with the document of its core at the addresses found, and its source still
 * naming the servers: every re-raise resolves them again.
 */
private class Entry(val source: ClientEntry?, val chain: EntryChain, val coreDocument: String?) {
    val hops: Array<FirstHop> get() = chain.nested.map { FirstHop(it.config.spec.mtu, it.config.spec.packetCost) }.toTypedArray()
}

/** Everything one raise needs, read before the session's lock is taken. */
private class Plan(
    val config: JSONObject,
    val parsed: WireGuardConfig,
    val policy: RouterPolicy,
    val entry: Entry,
    val band: HopBand,
    val cover: TrafficCover,
    val postQuantum: PostQuantumPeer?,
    val extraChannels: Int,
    val strict: Boolean,
)

/** What the running session was raised from, kept for its re-raises and live changes. */
private class Running(val plan: Plan, val proxy: ProxyProfile?) {
    val tunnel: Boolean get() = proxy == null
}

/**
 * The engine of `wireguard` and `awg` sessions, one object for each per process: reads the server,
 * raises the router on the interface or on a proxy port, and runs what goes beside the session.
 */
class AwgEngine internal constructor(
    private val family: WireGuardFamily,
    private val door: XrayDoor,
    private val routers: (protect: (Int) -> Boolean, bind: (Int, Long) -> Boolean) -> RouterLink,
    private val load: (Context) -> Unit,
    private val pause: suspend (Long) -> Unit,
    private val dispatcher: CoroutineDispatcher,
) : TunnelEngine() {

    constructor(family: WireGuardFamily, door: XrayDoor) : this(
        family,
        door,
        { protect, bind -> GoRouter(newRouter(TAG, protect, bind)) },
        EngineProcess::load,
        { millis -> delay(millis) },
        Dispatchers.IO,
    )

    private val session = EngineSession<RouterLink>(::lower)

    @Volatile
    private var scope: CoroutineScope? = null

    @Volatile
    private var running: Running? = null

    @Volatile
    private var refusals = newRefusals()

    @Volatile
    private var pauses = newPauses(JSONObject())

    @Volatile
    private var own: List<InetAddress> = emptyList()

    @Volatile
    private var strictSplit = StrictSplitState.OFF

    @Volatile
    private var appBlock = AppBlockState.OFF

    @Volatile
    private var guard: FlowOwnerGuard? = null

    @Volatile
    private var hopBand = HopBand.NONE

    @Volatile
    private var cover = TrafficCover.NONE

    @Volatile
    private var postQuantum: PostQuantumPeer? = null

    @Volatile
    private var listening = ""

    /** Written under the session's gate. Let in again at each port this session raises, gone with the session. */
    @Volatile
    private var guests: List<ProxyGuest> = emptyList()

    @Volatile
    private var watch: Job? = null

    @Volatile
    private var measuringStopped = false

    /** The router the XRay door was opened for, the door goes down with it. */
    private var doorOwner: RouterLink? = null

    private val doorLock = Any()

    @Volatile
    private var channel = 0L

    @Volatile
    private var metered = false

    @Volatile
    private var channelRefused = false

    /** In the session's count, the routers lowered under it included. */
    @Volatile
    private var meteredCeiling = NO_METERED_CEILING

    /** What the routers this session lowered had counted: each new one counts from zero. */
    @Volatile
    private var meteredBefore = 0L

    @Volatile
    private var retries: Job? = null

    internal var serverOf: (String) -> InetAddress = { resolveServer(it) }

    override fun onInitialize(context: Context) {
        load(context)
        scope?.cancel()
        scope = CoroutineScope(SupervisorJob() + dispatcher)
    }

    override val ownResolvers: List<InetAddress> get() = own

    override suspend fun startTunnel(config: JSONObject, builder: InterfaceBuilder, protect: (Int) -> Boolean) {
        val ticket = session.ticket()
        refusals = newRefusals()
        meteredBefore = 0L
        val plan = raising { planOf(config, extraChannels = if (takesSecondChannelIn(config)) 1 else 0) }
        raiseTunnel(plan, builder, protect, ticket, replacing = false)
    }

    override suspend fun startProxy(config: JSONObject, protect: (Int) -> Boolean) {
        val ticket = session.ticket()
        refusals = newRefusals()
        val plan = raising { planOf(config, extraChannels = 0) }
        val profile = inputs.proxyProfile(config)
        synchronized(session.gate) {
            guests = emptyList()
            raiseProxy(plan, profile, protect, ticket)
        }
    }

    /** The address that answered serves this raise alone. The plan keeps the name for later re-raises. */
    private fun planOf(sent: JSONObject, extraChannels: Int): Plan {
        val answering = AnsweringAddress.of(sent)
        val config = AnsweringAddress.without(sent)
        val resolve: (String) -> InetAddress = answering?.let { address ->
            { _ -> address.also { inputs.reached(SessionStep.RESOLVED) } }
        } ?: serverOf
        val parsed = WireGuardConfig.ofSession(config, family, context.packageName, resolve)
        return Plan(
            config,
            parsed,
            policyOf(context, config, tunnelled = true),
            entryOf(config),
            hopBandOf(config),
            trafficCoverOf(config, parsed.spec.resolvers),
            postQuantumPeerOf(config),
            extraChannels,
            config.optBoolean(FlowOwnerGuard.CONFIG_KEY, true),
        )
    }

    private fun entryOf(config: JSONObject): Entry = entryOf(ClientEntry.of(config))

    private fun entryOf(source: ClientEntry?): Entry {
        val chain = EntryChain.of(source, serverOf)
        return Entry(source, chain, chain.core?.let { entryDocumentAt(it.document, it.hostName, serverOf) })
    }

    /**
     * A re-raise ([replacing]) lowers the running router only once the new interface stands.
     * A failure while the old router still runs puts back what the attempt changed and is thrown on.
     */
    private fun raiseTunnel(
        plan: Plan,
        builder: InterfaceBuilder,
        protect: (Int) -> Boolean,
        ticket: Int,
        replacing: Boolean,
        expected: RouterLink? = null,
        otherPath: Boolean = false,
    ): Boolean = synchronized(session.gate) {
        if (session.stoppedSince(ticket)) return false
        val previous = session.running
        if (!replacing && previous != null) {
            Log.w(TAG, "Session already up")
            return false
        }
        if (expected != null && previous !== expected) return false
        val previousResolvers = own
        val previousStrict = strictSplit
        val previousBlock = appBlock
        val previousGuard = guard
        val previousPauses = pauses
        val previousInterface = rememberedInterface()
        val previousPath = inputs.pathMtu
        if (otherPath) inputs.pathMtu = 0
        var created: RouterLink? = null
        try {
            val spec = plan.parsed.spec
            own = resolverAddressesFor(spec, plan.policy)
            configure(builder, spec, *plan.entry.hops)
            pauses = newPauses(plan.config)
            val built = FlowOwnerGuard.forConfig(
                context, plan.strict, spec, own.ifEmpty { spec.resolvers }.toSet(), refusals, pauses,
            ) { inputs.underlayTransport() }
            strictSplit = built.strictSplit
            appBlock = built.appBlock
            guard = built.guard
            val router = routers(protect, ::bindToChannel)
            created = router
            built.guard?.let { router.setOwner(GuardOwner(it)) }
            router.setMeteredBudget(object : MeteredBudget {
                override fun spent() {
                    if (session.running === router) inputs.meteredBudgetSpent()
                }
            })
            router.followOrLog(connectedNetworksText(spec.followed))
            router.resolversOrLog()
            val raised = session.raising(router, ticket) {
                handOff(
                    builder,
                    "The router did not start",
                    beforeHandoff = { previous?.let(::lowerCounted) },
                    prepare = { nameEntry(router, plan, protect) },
                ) { descriptor ->
                    router.start(
                        descriptor, interfaceMtu, plan.parsed.addressList, plan.parsed.uapi, plan.policy.document,
                        own.wireList(), spec.resolvers.wireList(), plan.extraChannels,
                    )
                }
            }
            if (!raised) return false
            running = Running(plan, null)
            beside(router, plan)
            channelAfterRaise()
            watchHandshake(router)
            true
        } catch (e: Exception) {
            created?.let(::lower)
            if (session.running === previous) {
                own = previousResolvers
                strictSplit = previousStrict
                appBlock = previousBlock
                guard = previousGuard
                pauses = previousPauses
                restoreInterface(previousInterface)
                inputs.pathMtu = previousPath
            }
            throw e
        }
    }

    /** Under the session's gate, with no router up. */
    private fun raiseProxy(plan: Plan, profile: ProxyProfile, protect: (Int) -> Boolean, ticket: Int): Boolean {
        if (session.running != null) {
            Log.w(TAG, "Session already up")
            return false
        }
        val spec = plan.parsed.spec
        val mtu = chooseMtuWithoutInterface(spec, *plan.entry.hops)
        val router = routers(protect, ::bindToChannel)
        router.followOrLog(connectedNetworksText(spec.followed))
        val raised = try {
            session.raising(router, ticket) {
                nameEntry(router, plan, protect)
                router.startProxy(
                    profile.address, profile.user, profile.password, mtu, plan.parsed.addressList, plan.parsed.uapi,
                    plan.policy.document, spec.resolvers.wireList(),
                )
            }
        } catch (e: Exception) {
            // The app checked the port before the start, so it was taken in between.
            val busy = router.proxyPortRefused()
            lower(router)
            if (busy) throw PortBusyException("The proxy port ${profile.address} was taken before it opened", e)
            throw RaiseException("The router did not open the port: ${e.javaClass.simpleName}", e)
        }
        if (!raised) return false
        listening = router.proxyAddress()
        running = Running(plan, profile)
        guests = guests.filter { it.letIn(router) }
        beside(router, plan)
        announceUp()
        return true
    }

    /** The servers of the chain and the XRay door, named to the router before it starts. */
    private fun nameEntry(router: RouterLink, plan: Plan, protect: (Int) -> Boolean) {
        val chain = plan.entry.chain
        router.setEntries(chain.nested.raisedAt(hopMtus))
        closeDoor()
        val xray = chain.core
        if (xray == null) {
            router.setEntryDoor("", "", "")
            return
        }
        synchronized(doorLock) {
            door.open(plan.entry.coreDocument ?: xray.document, chain.beneath.raisedAt(streamHopMtus(chain.beneath.map { it.config.spec })), protect)
            doorOwner = router
        }
        router.setEntryDoor(xray.door.address, xray.door.user, xray.door.password)
    }

    private fun closeDoor() = synchronized(doorLock) {
        if (doorOwner != null) {
            door.close()
            doorOwner = null
        }
    }

    /** Also what a stop calls off the gate for a router still being raised. */
    private fun lower(router: RouterLink) {
        router.stop()
        synchronized(doorLock) {
            if (doorOwner === router) {
                door.close()
                doorOwner = null
            }
        }
    }

    /** Hopping and cover always, so a plan of nothing stops what the last session ran. */
    private fun beside(router: RouterLink, plan: Plan) {
        hopBand = plan.band
        cover = plan.cover
        postQuantum = plan.postQuantum
        router.hop(plan.band)
        router.cover(plan.cover)
        plan.postQuantum?.let { router.setPostQuantum(it.address, it.port) }
    }

    private fun watchHandshake(router: RouterLink) {
        watch?.cancel()
        watch = scope?.launch {
            try {
                var waited = 0L
                while (waited < HANDSHAKE_TIMEOUT_MS) {
                    if (session.running !== router) return@launch
                    if (router.lastHandshakeSeconds() > 0) {
                        announceUp()
                        return@launch
                    }
                    val step = handshakeStep(waited)
                    pause(step)
                    waited += step
                }
                fail(router, "The server did not answer the handshake", ErrorCode.HANDSHAKE_TIMEOUT)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Log.w(TAG, "Watching the handshake failed: ${e.javaClass.simpleName}")
                fail(router, "The router failed while the handshake was awaited", ErrorCode.TUNNEL_ERROR, FailureStage.ENGINE_EXITED)
            }
        }
    }

    /** A session replaced since says nothing: the failure was the old one's. */
    private fun fail(router: RouterLink, message: String, code: ErrorCode, stage: FailureStage? = null) {
        val lowered = synchronized(session.gate) {
            if (session.running !== router) return
            session.lower()
        }
        if (!lowered) return
        state.set(TunnelState.DISCONNECTED)
        reportError(message, code, stage)
    }

    override fun stop() {
        watch?.cancel()
        retries?.cancel()
        listening = ""
        if (!session.stop()) Log.w(TAG, "Nothing to stop")
        closeDoor()
        running = null
        guests = emptyList()
        state.set(TunnelState.DISCONNECTED)
    }

    override suspend fun restartTunnel(builder: InterfaceBuilder, protect: (Int) -> Boolean) {
        val current = running ?: throw SessionException("No config kept to raise the session again")
        if (!current.tunnel) throw SessionException("A proxy port is raised again as a port")
        // Before the lookup, which may outlast a stop and the start after it.
        val ticket = session.ticket()
        val router = session.running
        val plan = current.plan.withServer(reparsed(current.plan), entryAgain(current.plan.entry))
        raiseTunnel(plan, builder, protect, ticket, replacing = true, expected = router)
    }

    override suspend fun restartProxy(protect: (Int) -> Boolean) {
        val current = running ?: throw SessionException("No config kept to raise the port again")
        val profile = current.proxy ?: throw SessionException("The session has no proxy port")
        val ticket = session.ticket()
        val router = session.running
        val plan = current.plan.withServer(reparsed(current.plan), entryAgain(current.plan.entry))
        synchronized(session.gate) {
            if (session.stoppedSince(ticket) || session.running !== router) return
            session.lower()
            raiseProxy(plan, profile, protect, ticket)
        }
    }

    /** The server may have moved on this network. Where its name does not resolve here, the last address stands. */
    private fun reparsed(plan: Plan): WireGuardConfig = try {
        WireGuardConfig.ofSession(plan.config, family, context.packageName, serverOf)
    } catch (e: UnknownHostException) {
        Log.w(TAG, "The server's name did not resolve here; the last address stands")
        plan.parsed
    }

    /** On a network where a name of the chain does not resolve, the addresses of the last raise stand. */
    private fun entryAgain(entry: Entry): Entry {
        val source = entry.source ?: return entry
        return try {
            entryOf(source)
        } catch (e: UnknownHostException) {
            Log.w(TAG, "A name of the chain did not resolve here; the last addresses stand")
            entry
        }
    }

    /** A re-raise runs the band and cover the session holds now beside the server read again. */
    private fun Plan.withServer(parsed: WireGuardConfig, entry: Entry = this.entry) =
        Plan(config, parsed, policy, entry, hopBand, this@AwgEngine.cover, this@AwgEngine.postQuantum, extraChannels, strict)

    override suspend fun rebuildInterface(builder: InterfaceBuilder, protect: (Int) -> Boolean): Boolean {
        val current = running ?: return false
        if (!current.tunnel) return false
        val router = session.running ?: return false
        val plan = current.plan.withServer(current.plan.parsed)
        return replaced(plan, builder, protect, router)
    }

    /**
     * A failure while [router] still runs is thrown on with it intact. One after it was lowered
     * ends the session with a tunnel error, unless a stop came meanwhile.
     */
    private fun replaced(
        plan: Plan,
        builder: InterfaceBuilder,
        protect: (Int) -> Boolean,
        router: RouterLink,
        otherPath: Boolean = false,
    ): Boolean {
        val ticket = session.ticket()
        return try {
            raiseTunnel(plan, builder, protect, ticket, replacing = true, expected = router, otherPath = otherPath)
        } catch (e: Exception) {
            if (session.running === router) throw e
            if (session.ticket() != ticket) return false
            Log.w(TAG, "The new interface did not come up: ${e.javaClass.simpleName}")
            reportError("The new interface did not come up", ErrorCode.TUNNEL_ERROR, FailureStage.ENGINE, e)
            stop()
            false
        }
    }

    override suspend fun applyConfig(config: JSONObject, builders: () -> InterfaceBuilder, protect: (Int) -> Boolean): LiveAnswer {
        val current = running ?: return LiveAnswer.UNKNOWN
        val router = session.running ?: return LiveAnswer.UNKNOWN
        val runningConfig = current.plan.config
        val change = when (
            val difference = LiveChange.between(runningConfig, config, documents = DPI_LIVE_KEYS, servers = SERVER_DATA_KEYS)
        ) {
            is LiveChange -> difference
            is LiveRefusal -> return LiveAnswer.waits(difference.waitsFor)
        }
        val chained = ClientEntry.of(runningConfig) != null || ClientEntry.of(config) != null
        if (change.server && (!current.tunnel || chained)) {
            return LiveAnswer.waits(if (current.tunnel) LiveWait.SERVER else LiveWait.ENGINE)
        }
        val policy = policyOf(context, config, tunnelled = true)
        val band = hopBandOf(config)
        val postQuantum = postQuantumPeerOf(config)
        val rebuild = current.tunnel &&
            (change.apps || change.server || resolverAddressesFor(current.plan.parsed.spec, policy) != own)
        if (rebuild) {
            val parsed = raising { WireGuardConfig.ofSession(config, family, context.packageName, serverOf) }
            val plan = Plan(
                config, parsed, policy, current.plan.entry, band, trafficCoverOf(config, parsed.spec.resolvers),
                postQuantum, current.plan.extraChannels, config.optBoolean(FlowOwnerGuard.CONFIG_KEY, true),
            )
            val taken = replaced(plan, builders(), protect, router, otherPath = change.server)
            return if (taken) LiveAnswer(true, flowsDropped = true) else LiveAnswer.UNKNOWN
        }
        val nextCover = trafficCoverOf(config, current.plan.parsed.spec.resolvers)
        synchronized(session.gate) {
            if (session.running !== router || running !== current) return LiveAnswer.UNKNOWN
            if (change.rules && !policyTaken(router, policy.document)) return LiveAnswer.UNKNOWN
            pauses.take(config)
            if (band != hopBand) {
                hopBand = band
                router.hop(band)
            }
            if (nextCover != cover) {
                cover = nextCover
                router.cover(nextCover)
            }
            val plan = current.plan
            running = Running(
                Plan(config, plan.parsed, policy, plan.entry, band, nextCover, plan.postQuantum, plan.extraChannels, plan.strict),
                current.proxy,
            )
            return LiveAnswer.TAKEN
        }
    }

    private fun policyTaken(router: RouterLink, policy: String): Boolean = try {
        router.setPolicy(policy)
    } catch (e: Exception) {
        Log.w(TAG, "The router did not take the new rules: ${e.javaClass.simpleName}")
        false
    }

    override fun setHopBand(band: HopBand) {
        val wanted = if (band.wanted) band else HopBand.NONE
        hopBand = wanted
        session.running?.hop(wanted)
    }

    override fun setTrafficCover(cover: TrafficCover) {
        this.cover = cover
        session.running?.cover(cover)
    }

    private fun RouterLink.hop(band: HopBand) = setPortHopping(band.from, band.to, band.minPeriod, band.maxPeriod, band.settleFor)

    private fun RouterLink.cover(cover: TrafficCover) =
        setTrafficCover(cover.mode, cover.minSize, cover.maxSize, cover.minPeriod, cover.maxPeriod, cover.quietFor, cover.targets)

    override fun takesSecondChannel(config: JSONObject): Boolean = !config.has("proxy") && takesSecondChannelIn(config)

    override val channelsInUse: Int get() = session.running?.channels() ?: 1

    private val room: Boolean get() = (running?.plan?.extraChannels ?: 0) > 0

    private fun bindToChannel(descriptor: Int, channel: Long): Boolean = inputs.bindToSecondChannel(descriptor, channel)

    override fun setSecondChannel(network: Long, metered: Boolean) {
        synchronized(session.gate) {
            if (network != channel) retries?.cancel()
            channel = network
            this.metered = network != 0L && metered
            channelRefused = false
            applyChannel()
        }
    }

    override fun retrySecondChannel() {
        synchronized(session.gate) {
            if (!channelRefused) return
            channelRefused = false
            session.running?.let { retryChannel(it) }
        }
    }

    override fun setMeteredCeiling(ceiling: Long) {
        synchronized(session.gate) {
            meteredCeiling = ceiling
            session.running?.let(::channelTaken)
        }
    }

    /** Under the session's gate. The count it reads goes down with the router. */
    private fun lowerCounted(previous: RouterLink) {
        meteredBefore += meteredOf(previous)
        session.lower()
    }

    private fun meteredOf(router: RouterLink): Long = try {
        router.sample().statistics.meteredSecondChannelBytes
    } catch (e: Exception) {
        Log.w(TAG, "The router did not say what it counted as metered: ${e.javaClass.simpleName}")
        0L
    }

    private val routerCeiling: Long
        get() = meteredCeiling.let { if (it == NO_METERED_CEILING) it else maxOf(0L, it - meteredBefore) }

    private fun channelAfterRaise() {
        retries?.cancel()
        applyChannel()
    }

    /** Under the session's gate. */
    private fun applyChannel() {
        val router = session.running ?: return
        if (channelTaken(router) || channel == 0L) return
        if (!room) {
            Log.i(TAG, "The session has no room for channel $channel")
            channel = 0L
            metered = false
            return
        }
        if (retries?.isActive != true) retryChannel(router)
    }

    private fun retryChannel(router: RouterLink) {
        val wanted = channel
        retries = scope?.launch {
            for (seconds in CHANNEL_RETRY_SECONDS) {
                pause(seconds * 1_000)
                synchronized(session.gate) {
                    if (session.running !== router || channel != wanted) return@launch
                    if (channelTaken(router)) return@launch
                }
            }
            synchronized(session.gate) {
                if (session.running === router && channel == wanted) channelRefused = true
            }
            Log.w(TAG, "The router refused channel $wanted on every try")
        }
    }

    private fun channelTaken(router: RouterLink): Boolean = try {
        router.useChannel(channel, metered, routerCeiling)
        true
    } catch (e: Exception) {
        Log.w(TAG, "The router did not take channel $channel: ${e.javaClass.simpleName}")
        false
    }

    override suspend fun pathNarrowerThanInterface(): Int {
        measuringStopped = false
        val router = session.running ?: return 0
        val plan = running?.plan ?: return 0
        val spec = plan.parsed.spec
        if (spec.mtu > 0) return 0
        val targets = (tunnelPeerGuesses(spec.addresses) + spec.resolvers.map { it.canonicalText() }).distinct()
        val ceiling = interfaceMtu
        // The search goes no lower than this with an IPv6 address, so there is nothing to find.
        if (spec.hasIpv6Address && ceiling <= IPV6_MINIMUM_MTU) return 0
        if (!answersBeforeMeasuring(router)) return 0
        val narrower = stoppable(::stopMeasuring) {
            narrowerPathMtu(targets, ceiling, IPV6_MINIMUM_MTU, { measuringStopped }) { all ->
                try {
                    router.measureMtuAmong(all.joinToString(","))
                } catch (e: Exception) {
                    Log.i(TAG, "No target answered the path measurement")
                    if (!measuringStopped) {
                        Log.w(TAG, "The path stays unmeasured; the interface takes ${minOf(IPV6_MINIMUM_MTU, ceiling)}")
                    }
                    null
                }
            }
        }
        return if (narrower > 0) narrower + plan.entry.hops.sumOf { it.packetCost } else narrower
    }

    /** A server changed live has not answered yet, and its silence would pass for a narrow path. */
    private suspend fun answersBeforeMeasuring(router: RouterLink): Boolean {
        var waited = 0L
        while (waited < HANDSHAKE_TIMEOUT_MS && !measuringStopped && session.running === router) {
            if (router.answered()) return true
            val step = handshakeStep(waited)
            pause(step)
            waited += step
        }
        return false
    }

    private fun RouterLink.answered(): Boolean = try {
        lastHandshakeSeconds() > 0
    } catch (e: Exception) {
        Log.w(TAG, "The router did not say when the server answered: ${e.javaClass.simpleName}")
        false
    }

    override fun stopMeasuring() {
        measuringStopped = true
        try {
            session.running?.stopMeasuring()
        } catch (e: Exception) {
            Log.w(TAG, "The router did not stop measuring: ${e.javaClass.simpleName}")
        }
    }

    override fun wakeAfterSleep() = onRouter("Waking the router failed") { wake() }

    override fun rebindSocket() = onRouter("Raising the session on a new socket failed") { raiseAgain() }

    override fun refreshBypassReach() = onRouter("Refreshing the bypass reading failed") { refreshReach() }

    override fun connectedNetworksChanged() {
        val followed = running?.plan?.parsed?.spec?.followed
        session.running?.followOrLog(connectedNetworksText(followed))
    }

    override fun underlayResolversGiven() {
        session.running?.resolversOrLog()
    }

    private inline fun onRouter(failure: String, call: RouterLink.() -> Unit) {
        val router = session.running ?: return
        try {
            router.call()
        } catch (e: Exception) {
            Log.w(TAG, "$failure: ${e.javaClass.simpleName}")
        }
    }

    private fun RouterLink.followOrLog(connected: String) {
        try {
            setConnectedNetworks(connected)
        } catch (e: Exception) {
            Log.w(TAG, "The router did not take the connected networks: ${e.javaClass.simpleName}")
        }
    }

    private fun RouterLink.resolversOrLog() {
        try {
            setNetworkResolvers(inputs.underlayResolvers.joinToString("\n") { it.dialableText() })
        } catch (e: Exception) {
            Log.w(TAG, "The router did not take the resolvers of the network: ${e.javaClass.simpleName}")
        }
    }

    override val proxyAddress: String get() = listening

    override val proxyClients: Int get() = session.running?.takeIf { running?.proxy != null }?.proxyClients()?.toInt() ?: -1

    override val proxyGuests: List<ProxyGuest>?
        get() = if (running?.proxy?.shared == true) guests.filterNot { it.over() } else null

    override fun admitProxyGuest(guest: ProxyGuest): Boolean = synchronized(session.gate) {
        val router = session.running ?: return false
        if (running?.proxy?.shared != true || !guest.letIn(router)) return false
        guests = guests.filterNot { it.over() } + guest
        true
    }

    override fun revokeProxyGuest(id: String): Boolean = synchronized(session.gate) {
        guests = guests.filterNot { it.id == id }
        session.running?.revokeProxyGuest(id) == true
    }

    private fun ProxyGuest.letIn(router: RouterLink): Boolean = try {
        router.admitProxyGuest(id, user, password, until, localNetwork)
        true
    } catch (e: Exception) {
        Log.w(TAG, "The port did not let a guest in: ${e.message}")
        false
    }

    override fun explainRouteOf(name: String, addresses: List<InetAddress>): String? =
        session.running?.explainRoute(name, addresses.joinToString(",") { it.canonicalText() })

    override fun appSession(): AppSession? {
        val current = running ?: return null
        return AppSession(current.plan.parsed.spec.takeIf { current.tunnel }, guard, pauses)
    }

    // Asked over UDP whatever [datagram] says.
    override fun resolverAnswersAt(resolver: InetAddress, datagram: Boolean): Boolean? =
        session.running?.resolverAnswers(resolver.canonicalText(), RESOLVER_PROBE_TIMEOUT_MS)

    override fun resolverCheckedAt(resolver: InetAddress, transport: String): String? =
        session.running?.checkResolver(resolver.canonicalText(), transport, RESOLVER_PROBE_TIMEOUT_MS)

    override fun askedThroughTunnel(name: String, resolver: InetAddress): String? =
        session.running?.lookupInTunnel(name, resolver.canonicalText(), RESOLVER_PROBE_TIMEOUT_MS)

    override fun forgetBypassName(name: String?) = onRouter("Forgetting a moved site failed") { forgetAutoBypass(name) }

    override fun recentNames(): List<String>? {
        val router = session.running ?: return null
        return try {
            router.recentNames().split('\n').filter { it.isNotEmpty() }
        } catch (e: Exception) {
            Log.w(TAG, "The router did not give its recent names: ${e.javaClass.simpleName}")
            null
        }
    }

    override fun sample(): TunnelStatistics {
        val router = session.running ?: return TunnelStatistics.EMPTY
        val reading = router.sample()
        return reading.statistics.copy(
            channels = reading.channels,
            secondChannel = inputs.secondChannel.asCarried(
                attached = reading.channels > 1,
                room = room,
                refused = channelRefused,
                noPathTo = reading.noPathTo,
            ).wire,
            secondChannelLink = reading.secondChannel,
            secondChannelMetered = metered,
            meteredSecondChannelBytes = meteredBefore + reading.statistics.meteredSecondChannelBytes,
            interfaceMtu = interfaceMtu,
            soleInterfaceMtu = soleInterfaceMtu,
            strictSplit = strictSplit.wire,
            appBlock = appBlock.wire,
        ).withRefusals(refusals)
    }
}
