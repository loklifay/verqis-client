package io.verqis.client.xray

import android.content.Context
import android.os.ParcelFileDescriptor
import go.Seq
import io.verqis.client.engines.libXray.FlowOwner
import io.verqis.client.engines.libXray.LibXray
import io.verqis.client.engines.libXray.Logger
import io.verqis.client.engines.libXray.ProcessNamer
import io.verqis.client.protocol.AppBlockState
import io.verqis.client.protocol.AppPauses
import io.verqis.client.protocol.AppSession
import io.verqis.client.protocol.EngineSlot
import io.verqis.client.protocol.ErrorCode
import io.verqis.client.protocol.FailureStage
import io.verqis.client.protocol.FlowAdmission
import io.verqis.client.protocol.FlowOwnerGuard
import io.verqis.client.protocol.FollowedNetworks
import io.verqis.client.protocol.InterfaceBuilder
import io.verqis.client.protocol.InterfaceSpec
import io.verqis.client.protocol.LiveAnswer
import io.verqis.client.protocol.LiveChange
import io.verqis.client.protocol.LiveRefusal
import io.verqis.client.protocol.LiveWait
import io.verqis.client.protocol.PortBusyException
import io.verqis.client.protocol.ProxyProfile
import io.verqis.client.protocol.RESOLVER_PROBE_TIMEOUT_MS
import io.verqis.client.protocol.RaiseException
import io.verqis.client.protocol.SessionException
import io.verqis.client.protocol.SessionStep
import io.verqis.client.protocol.StopCount
import io.verqis.client.protocol.StrictSplitState
import io.verqis.client.protocol.TunnelEngine
import io.verqis.client.protocol.TunnelState
import io.verqis.client.protocol.TunnelStatistics
import io.verqis.client.protocol.raising
import io.verqis.client.protocol.withRefusals
import io.verqis.client.util.GeoTables
import io.verqis.client.util.Log
import io.verqis.client.util.canonicalText
import io.verqis.client.wireguard.AnsweringAddress
import io.verqis.client.wireguard.ClientEntry
import io.verqis.client.wireguard.EntryChain
import io.verqis.client.wireguard.raisedAt
import io.verqis.client.wireguard.Door
import io.verqis.client.wireguard.WireGuardConfig
import java.io.File
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket
import java.net.UnknownHostException
import org.json.JSONObject
import org.json.JSONException

private const val TAG = "XrayEngine"
private const val CORE_TAG = "xrayCore"
private const val CONFIG_FILE = "config.json"

/** XRay has no keepalive: a session is judged silent only after a minute without an answer. */
private const val ANSWER_WINDOW_SECONDS = 60

/** The library, then the gomobile context a core reads: both stand before anything else of the natives is called. */
internal fun loadCore(context: Context) {
    EngineProcess.load(context)
    Seq.setContext(context)
}

/** The process's natives: the library, the gomobile context, and the core's log hooked once. */
internal class XrayRuntime(
    val core: XrayCore,
    val protection: ProtectionRegistry,
    val entries: EntryStarter,
    private val load: (Context) -> Unit,
) {
    private var logging = false

    @Synchronized
    fun prepare(context: Context) {
        load(context)
        if (logging) return
        logging = true
        val error = core.initLogger(CoreLogger)
        if (error.isNotEmpty()) Log.w(TAG, "The core's log is not attached: $error")
    }

    companion object {
        val PROCESS = XrayRuntime(LibXrayCore, XrayProtection.registry, RouterEntryStarter, ::loadCore)
    }
}

private object CoreLogger : Logger {
    override fun error(message: String) = Log.e(CORE_TAG, message)

    override fun warning(message: String) = Log.w(CORE_TAG, message)

    override fun write(bytes: ByteArray): Long {
        Log.w(CORE_TAG, String(bytes, Charsets.UTF_8))
        return bytes.size.toLong()
    }
}

/** The WireGuard-family servers the session raises itself, which the core goes through by their doors. */
private class Hop(
    /** Still naming the servers: every re-raise resolves them again. */
    val entry: ClientEntry.WireGuard,
    val chain: EntryChain,
)

/** The core's document with the server's address in place, and what it was made of. */
private class RaisedDocument(
    val hostName: String,
    val source: JSONObject,
    val document: String,
    val hop: Hop?,
    /** Read off [source]: putting an address in place changes no tag. */
    val tags: CounterTags,
)

/** What one session runs, published whole: a re-raise reads it while a live change replaces it. */
private class Session(
    /** Null for a proxy port, whose document was built for another inbound. */
    val config: JSONObject?,
    val spec: InterfaceSpec?,
    val hostName: String,
    /** Cleaned, with the servers still named: every re-raise resolves them again. */
    val source: JSONObject,
    val document: String,
    val tags: CounterTags,
    val followed: FollowedNetworks?,
    val hop: Hop?,
    val guard: FlowOwnerGuard?,
    val pauses: AppPauses,
    val strictSplit: StrictSplitState,
    val appBlock: AppBlockState,
    val proxy: ProxyProfile?,
    val namer: FlowNamer?,
) {
    fun with(document: String, hop: Hop?) =
        Session(config, spec, hostName, source, document, tags, followed, hop, guard, pauses, strictSplit, appBlock, proxy, namer)

    /** Under a [config] that changes neither the interface nor the core. */
    fun with(config: JSONObject) =
        Session(config, spec, hostName, source, document, tags, followed, hop, guard, pauses, strictSplit, appBlock, proxy, namer)

    /** The core running on goes on asking the guard it was started with. */
    fun judgedBy(running: Session) = Session(
        config, spec, hostName, source, document, tags, followed, hop,
        running.guard, running.pauses, running.strictSplit, running.appBlock, proxy, namer
    )

    val owner: FlowOwner? = guard?.let { judge ->
        FlowOwner { network, sourceIP, sourcePort, targetIP, targetPort, local ->
            when (judge.admit(network, sourceIP, sourcePort, targetIP, targetPort, local)) {
                FlowAdmission.REFUSED -> LibXray.FlowRefused
                FlowAdmission.ADMITTED -> LibXray.FlowAdmitted
                FlowAdmission.ADMITTED_LOCALLY -> LibXray.FlowAdmittedLocally
            }
        }
    }

    val processNamer: ProcessNamer? = namer?.let { flows ->
        ProcessNamer { network, sourceIP, sourcePort, targetIP, targetPort ->
            flows.name(network, sourceIP, sourcePort, targetIP, targetPort)
        }
    }
}

/**
 * The engine of `xray` and `ssxray` sessions, one object per process: the core and its counters are
 * the process's. Start, re-raises, live changes and stop are serialized on one lock, so a stop
 * that comes while a start still resolves names leaves nothing raised.
 */
class XrayEngine internal constructor(private val runtime: XrayRuntime) : TunnelEngine() {

    constructor() : this(XrayRuntime.PROCESS)

    private val core: XrayCore get() = runtime.core

    private val lock = Any()

    /** Taken by a sample and by a core stopping, so a last reading is never counted twice. */
    private val counters = Any()

    private val stops = StopCount()

    @Volatile
    private var session: Session? = null

    @Volatile
    private var coreRunning = false

    @Volatile
    private var tags = CounterTags.NONE

    /** The interface's descriptor, held by the engine: the core never closes it. */
    private var descriptor: Int? = null

    private var entry: AutoCloseable? = null

    private val totals = CoreTotals()

    private var sentFloor = 0L

    @Volatile
    private var refusals = newRefusals()

    internal var addressesOf: (String) -> List<InetAddress> = { resolveServerAddresses(it) }

    internal var connects: Dials.(InetAddress, Int, Int, (Int) -> Boolean) -> Boolean = ::connectsPastTunnel

    internal var closeDescriptor: (Int) -> Unit = { ParcelFileDescriptor.adoptFd(it).close() }

    internal var reachBudgetMillis = REACH_BUDGET_MILLIS

    override fun onInitialize(context: Context) {
        runtime.prepare(context)
    }

    override suspend fun startTunnel(config: JSONObject, builder: InterfaceBuilder, protect: (Int) -> Boolean) {
        val ticket = stops.ticket()
        if (session != null) {
            Log.w(TAG, "Session already up")
            return
        }
        refusals = newRefusals()
        val spec = interfaceSpecOf(config, context.packageName)
        val raised = raisedDocument(config, coreDocumentOf(config, InterfaceInbound), protect)
        synchronized(lock) {
            if (stops.stoppedSince(ticket)) return
            val prepared = tunnelSession(config, spec, raised)
            configure(builder, spec)
            runtime.protection.install(protect)
            handOff(builder, "The core did not start", beforeHandoff = {}) { taken ->
                runOnDescriptor(prepared, taken, protect)
                descriptor = taken
            }
            session = prepared
            announceUp()
        }
    }

    override suspend fun startProxy(config: JSONObject, protect: (Int) -> Boolean) {
        val ticket = stops.ticket()
        if (session != null) {
            Log.w(TAG, "Session already up")
            return
        }
        refusals = newRefusals()
        val profile = inputs.proxyProfile(config)
        val raised = raisedDocument(config, coreDocumentOf(config, profile.inbound()), protect)
        synchronized(lock) {
            if (stops.stoppedSince(ticket)) return
            val prepared = Session(
                null, null, raised.hostName, raised.source, raised.document, raised.tags, FollowedNetworks.of(config),
                raised.hop, null, newPauses(config), StrictSplitState.OFF, AppBlockState.OFF, profile, null
            )
            runtime.protection.install(protect)
            runCore(prepared, null)
            session = prepared
            announceUp()
        }
    }

    override fun rebindSocket() {
        val current = session ?: return
        if (!coreRunning) return
        val next = raisedAgain(current, runtime.protection::protect)
        synchronized(lock) {
            if (session !== current) return
            restartCoreLocked(next, descriptor) { e ->
                Log.w(TAG, "The core did not start on the new socket: ${e.javaClass.simpleName}")
                reportError("The core did not start again", ErrorCode.of(e), FailureStage.ofRaise(e), e)
            }
        }
    }

    override suspend fun restartTunnel(builder: InterfaceBuilder, protect: (Int) -> Boolean) {
        val current = session
        val spec = current?.spec ?: throw SessionException("No tunnel to raise again")
        val next = raisedAgain(current, protect)
        synchronized(lock) {
            if (session !== current) throw SessionException("The session ended while it was raised again")
            configure(builder, spec)
            runtime.protection.install(protect)
            handOff(builder, "The core did not start", beforeHandoff = ::stopCore) { taken ->
                try {
                    runOnDescriptor(next, taken, protect)
                } catch (e: Exception) {
                    stopLocked()
                    throw e
                }
                replaceDescriptor(taken)
            }
            session = next
            announceUp()
        }
    }

    override suspend fun restartProxy(protect: (Int) -> Boolean) {
        val current = session
        if (current?.proxy == null || descriptor != null) throw SessionException("No proxy port to raise again")
        val next = raisedAgain(current, protect)
        synchronized(lock) {
            if (session !== current) throw SessionException("The session ended while it was raised again")
            runtime.protection.install(protect)
            restartCoreLocked(next, null) { throw it }
            announceUp()
        }
    }

    /** Runs [next] in place of the running core. One that does not come up ends the session once [failed] hears why. */
    private fun restartCoreLocked(next: Session, onDescriptor: Int?, failed: (Exception) -> Unit) {
        stopCore()
        try {
            runtime.protection.register()
            runCore(next, onDescriptor)
        } catch (e: Exception) {
            try {
                failed(e)
            } finally {
                stopLocked()
            }
            return
        }
        session = next
    }

    /**
     * The lightest way that takes [config]: outbounds replaced in the running core, the core restarted
     * on the same interface, or a new interface. A new core that does not come up gives way to the previous one.
     */
    override suspend fun applyConfig(config: JSONObject, builders: () -> InterfaceBuilder, protect: (Int) -> Boolean): LiveAnswer {
        val current = session ?: return LiveAnswer.UNKNOWN
        val running = current.config ?: return LiveAnswer.waits(LiveWait.ENGINE)
        val kept = AnsweringAddress.without(config)
        val change = when (val difference = LiveChange.between(running, kept, documents = DOCUMENT_KEYS)) {
            is LiveChange -> difference
            is LiveRefusal -> return LiveAnswer.waits(difference.waitsFor)
        }
        if (!change.apps && !change.server && !change.rules) return keptRunning(current, kept)
        val spec = interfaceSpecOf(config, context.packageName)
        val raised = raisedDocument(config, coreDocumentOf(config, InterfaceInbound), protect)
        synchronized(lock) {
            if (session !== current || !coreRunning) return LiveAnswer.UNKNOWN
            val next = tunnelSession(config, spec, raised)
            session = next
            val waitsFor = if (change.server) LiveWait.SERVER else LiveWait.OTHER
            val sameInterface = !change.apps && current.spec?.buildsSameInterface(spec) == true
            return if (sameInterface) {
                swappedOutbounds(current, next, kept, waitsFor) ?: onSameInterface(current, next, protect, waitsFor)
            } else {
                onNewInterface(current, next, builders, protect, waitsFor)
            }
        }
    }

    /** Nothing the interface or the core reads differs. */
    private fun keptRunning(current: Session, kept: JSONObject): LiveAnswer = synchronized(lock) {
        if (session !== current || !coreRunning || current.spec == null) return LiveAnswer.UNKNOWN
        current.pauses.take(kept)
        session = current.with(kept)
        LiveAnswer.TAKEN
    }

    /** Null when the running core takes [next] only by a restart. A first hop is raised with the core, so it always restarts. */
    private fun swappedOutbounds(current: Session, next: Session, kept: JSONObject, waitsFor: String): LiveAnswer? {
        if (current.hop != null || next.hop != null) return null
        return when (val error = core.swapOutbounds(next.document.toByteArray())) {
            "", FLOWS_DROPPED -> {
                current.pauses.take(kept)
                session = next.judgedBy(current)
                retag(next.tags)
                LiveAnswer(true, flowsDropped = error == FLOWS_DROPPED)
            }
            OUTBOUNDS_DIFFER -> null
            else -> {
                Log.w(TAG, "The running core kept its outbounds: $error")
                session = current
                LiveAnswer.waits(waitsFor)
            }
        }
    }

    private fun onSameInterface(current: Session, next: Session, protect: (Int) -> Boolean, waitsFor: String): LiveAnswer {
        stopCore()
        try {
            runtime.protection.install(protect)
            runCore(next, descriptor)
        } catch (e: Exception) {
            return rolledBack(current, e, waitsFor) { runCore(current, descriptor) }
        }
        return LiveAnswer(true, flowsDropped = true)
    }

    /** The system tears the old interface down at the new `establish`, so going back takes one more. */
    private fun onNewInterface(
        current: Session,
        next: Session,
        builders: () -> InterfaceBuilder,
        protect: (Int) -> Boolean,
        waitsFor: String,
    ): LiveAnswer {
        val memo = rememberedInterface()
        var oldStopped = false
        try {
            establishFor(next, builders(), protect) {
                stopCore()
                oldStopped = true
            }
        } catch (e: Exception) {
            restoreInterface(memo)
            if (!oldStopped) {
                session = current
                throw e
            }
            return rolledBack(current, e, waitsFor) { establishFor(current, builders(), protect) {} }
        }
        return LiveAnswer(true, flowsDropped = true)
    }

    private fun establishFor(next: Session, builder: InterfaceBuilder, protect: (Int) -> Boolean, beforeHandoff: () -> Unit) {
        val spec = checkNotNull(next.spec) { "A proxy session has no interface" }
        configure(builder, spec)
        runtime.protection.install(protect)
        handOff(builder, "The core did not start", beforeHandoff) { taken ->
            runOnDescriptor(next, taken, protect)
            replaceDescriptor(taken)
        }
    }

    /** Raises [previous] again after the new core did not come up, and ends the session only when it does not either. */
    private fun rolledBack(previous: Session, failure: Exception, waitsFor: String, raise: () -> Unit): LiveAnswer {
        Log.w(TAG, "The changed session did not come up, the previous one is raised again: ${failure.javaClass.simpleName}")
        session = previous
        try {
            raise()
        } catch (e: Exception) {
            failure.addSuppressed(e)
            return failedLive(failure)
        }
        return LiveAnswer.waits(waitsFor)
    }

    private fun failedLive(failure: Exception): LiveAnswer {
        Log.w(TAG, "The changed session did not come up: ${failure.javaClass.simpleName}")
        reportError("The changed session did not come up", ErrorCode.TUNNEL_ERROR, FailureStage.ENGINE, failure)
        stopLocked()
        return LiveAnswer.UNKNOWN
    }

    override fun stop() {
        stops.stopped()
        synchronized(lock) { stopLocked() }
    }

    private fun stopLocked() {
        if (!coreRunning && session == null && descriptor == null) Log.w(TAG, "Nothing to stop")
        stopCore()
        synchronized(counters) { totals.sessionEnded() }
        core.forgetBypassCounts()
        descriptor?.let(closeDescriptor)
        descriptor = null
        session = null
        state.set(TunnelState.DISCONNECTED)
    }

    /** The last reading joins the totals in the same step the core stops, so no sample counts it twice. */
    private fun stopCore() {
        val wasRunning = synchronized(counters) {
            val running = coreRunning
            if (running) totals.coreStopping(reading(tags))
            coreRunning = false
            tags = CounterTags.NONE
            running
        }
        if (wasRunning) {
            val error = core.stopXray()
            if (error.isNotEmpty()) Log.w(TAG, "The core did not stop cleanly: $error")
        }
        closeEntry()
    }

    /** The descriptor is the engine's until the core runs on it: a core that did not start leaves it to close. */
    private fun runOnDescriptor(next: Session, taken: Int, protect: (Int) -> Boolean) {
        try {
            runtime.protection.install(protect)
            runCore(next, taken)
        } catch (e: Exception) {
            closeDescriptor(taken)
            throw e
        }
    }

    private fun replaceDescriptor(taken: Int) {
        descriptor?.let(closeDescriptor)
        descriptor = taken
    }

    private fun runCore(next: Session, onDescriptor: Int?) {
        synchronized(counters) { sentFloor = 0 }
        Log.i(TAG, "xray ${core.version()}")
        tellConnected(next.followed)
        entry = next.hop?.let(::openEntry)
        val directory = GeoTables.directory(context).absolutePath
        val error = try {
            withConfigFile(File(context.cacheDir, CONFIG_FILE), next.document) { path ->
                if (onDescriptor == null) {
                    core.runXray(directory, path, CORE_MEMORY)
                } else {
                    core.runXrayOnTun(directory, path, CORE_MEMORY, onDescriptor, interfaceMtu, next.owner, next.processNamer)
                }
            }
        } catch (e: Exception) {
            closeEntry()
            throw e
        }
        if (error.isNotEmpty()) {
            closeEntry()
            Log.w(TAG, "The core did not start: $error")
            // The port was checked before the start, so it was taken in between.
            next.proxy?.takeIf { core.listenRefused() }?.let {
                throw PortBusyException("The proxy port ${it.address} was taken before it opened")
            }
            throw RaiseException("The core did not start")
        }
        synchronized(counters) {
            tags = next.tags
            coreRunning = true
        }
    }

    private fun openEntry(hop: Hop): AutoCloseable = try {
        val servers = hop.chain.nested
        runtime.entries.start(servers.raisedAt(streamHopMtus(servers.map { it.config.spec })), runtime.protection::protect)
    } catch (e: Exception) {
        throw RaiseException("The first hop did not come up: ${e.javaClass.simpleName}", e)
    }

    private fun closeEntry() {
        entry?.close()
        entry = null
    }

    private fun tellConnected(followed: FollowedNetworks?) {
        val error = core.setConnectedSubnets(connectedNetworksText(followed))
        if (error.isNotEmpty()) Log.w(TAG, "The core did not take the connected networks: $error")
    }

    override fun connectedNetworksChanged() {
        tellConnected(session?.followed)
    }

    private fun tunnelSession(config: JSONObject, spec: InterfaceSpec, raised: RaisedDocument): Session {
        val pauses = newPauses(config)
        val built = guardOf(config, spec, pauses)
        return Session(
            AnsweringAddress.without(config), spec, raised.hostName, raised.source, raised.document, raised.tags,
            FollowedNetworks.of(config), raised.hop, built.guard, pauses, built.strictSplit, built.appBlock, null,
            FlowNamer.of(context, raised.source),
        )
    }

    private fun guardOf(config: JSONObject, spec: InterfaceSpec, pauses: AppPauses): FlowOwnerGuard.Built = FlowOwnerGuard.forConfig(
        context,
        config.optBoolean(FlowOwnerGuard.CONFIG_KEY, true),
        spec,
        spec.resolvers.toSet(),
        refusals,
        pauses,
    ) { inputs.underlayTransport() }

    /** What every raise reads off [config] before it takes the lock. A name that resolves nowhere fails it. */
    private fun raisedDocument(config: JSONObject, source: JSONObject, protect: (Int) -> Boolean): RaisedDocument {
        val hostName = config.getString("hostName")
        val hop = raising { hopOf(config) }
        val document = raising { resolvedDocument(source, hostName, hop != null, protect, AnsweringAddress.of(config)) }
        return RaisedDocument(hostName, source, document, hop, CounterTags.of(source, tunnelOutboundsOf(config)))
    }

    /** XRay in a chain's entry is the AmneziaWG process's to raise, this session ignores it. */
    private fun hopOf(config: JSONObject): Hop? {
        val entry = ClientEntry.of(config) as? ClientEntry.WireGuard ?: return null
        return if (entry.door == null) null else Hop(entry, chainOf(entry))
    }

    private fun chainOf(entry: ClientEntry.WireGuard): EntryChain {
        val chain = EntryChain.of(entry) { addressesOf(it).first() }
        if (chain.core != null) throw JSONException("The chain holds two XRay cores")
        return chain
    }

    private fun raisedAgain(current: Session, protect: (Int) -> Boolean): Session =
        current.with(resolvedAgain(current, protect), current.hop?.let(::hopAgain))

    /** On a network where a name of the chain does not resolve, the addresses of the last raise stand. */
    private fun hopAgain(hop: Hop): Hop = try {
        Hop(hop.entry, chainOf(hop.entry))
    } catch (e: UnknownHostException) {
        Log.w(TAG, "A name of the chain did not resolve here; the last addresses stand")
        hop
    }

    /** On a network where the server's name does not resolve, the address of the last one stands. */
    private fun resolvedAgain(current: Session, protect: (Int) -> Boolean): String = try {
        resolvedDocument(current.source, current.hostName, current.hop != null, protect)
    } catch (e: UnknownHostException) {
        Log.w(TAG, "The server's name did not resolve here; the last address stands")
        current.document
    }

    /**
     * The document with each server's name replaced by an address found past the tunnel. The first
     * name must resolve, another that does not in time stays a name for the core. [answering]
     * stands for the server's one name on this raise alone.
     */
    private fun resolvedDocument(
        source: JSONObject,
        hostName: String,
        behindHop: Boolean,
        protect: (Int) -> Boolean,
        answering: InetAddress? = null,
    ): String {
        val names = XrayDocument.namesToResolve(source, hostName)
        val ports = if (behindHop) emptyMap() else XrayDocument.tcpPorts(source)
        val answers = eachWithin(names, reachBudgetMillis, answeredFor(names, answering)) { name, found, left ->
            chosenAddress(found, ports[name], left, protect)
        }
        return XrayDocument.withServersAt(source, names, answers).toString()
    }

    /** A document naming more servers than one does not say which the client's probe answered for. */
    private fun answeredFor(names: List<String>, answering: InetAddress?): (String) -> List<InetAddress> {
        if (answering == null) return addressesOf
        val named = names.filterNot(::isAddress)
        val server = named.singleOrNull() ?: run {
            Log.w(TAG, "The document names ${named.size} servers, so the address that answered the client is not used")
            return addressesOf
        }
        return { name ->
            if (name.equals(server, ignoreCase = true)) {
                inputs.reached(SessionStep.RESOLVED)
                listOf(answering)
            } else {
                addressesOf(name)
            }
        }
    }

    /** Behind a first hop or over UDP a direct connection says nothing of the server: the first address stands. */
    private fun chosenAddress(found: List<InetAddress>, port: Int?, left: Long, protect: (Int) -> Boolean): InetAddress {
        if (found.size < 2 || port == null || left <= 0) return found.first()
        return firstConnecting(found, budgetMillis = left) { address, timeout -> connects(address, port, timeout, protect) }
            ?: found.first()
    }

    private fun connectsPastTunnel(
        dials: Dials,
        address: InetAddress,
        port: Int,
        timeoutMillis: Int,
        protect: (Int) -> Boolean,
    ): Boolean = dials.hold(Socket()) { socket ->
        socket.bind(null)
        val protected = ParcelFileDescriptor.fromSocket(socket).use { protect(it.fd) }
        if (!protected) return@hold false
        inputs.underlayNetwork()?.bindSocket(socket)
        socket.connect(InetSocketAddress(address, port), timeoutMillis)
        true
    }

    override val hasHandshake: Boolean get() = false

    override val proxyAddress: String get() = session?.proxy?.address.orEmpty()

    private fun liveTags(): String? = tags.own.takeIf { coreRunning && it.isNotEmpty() }?.joinToString(",")

    override fun answeredWithin(timeoutMillis: Int): Boolean = liveTags()?.let { core.answers(it, timeoutMillis) } ?: false

    override fun resolverAnswersAt(resolver: InetAddress, datagram: Boolean): Boolean? =
        liveTags()?.let { core.resolverAnswers(it, resolver.canonicalText(), RESOLVER_PROBE_TIMEOUT_MS, datagram) }

    override fun askedThroughTunnel(name: String, resolver: InetAddress): String? =
        liveTags()?.let { core.lookup(it, name, resolver.canonicalText(), RESOLVER_PROBE_TIMEOUT_MS) }

    override fun explainRouteOf(name: String, addresses: List<InetAddress>): String? =
        core.explainRoute(name, addresses.joinToString(",") { it.canonicalText() }).ifEmpty { null }

    override fun appSession(): AppSession? = session?.let { AppSession(it.spec, it.guard, it.pauses) }

    override fun sample(): TunnelStatistics {
        val current = session
        val reading = synchronized(counters) {
            if (!coreRunning || tags.tunnel.isEmpty()) return TunnelStatistics.EMPTY
            totals.of(reading(tags))
        }
        val bypass = BypassCounts.of(core.bypassCounts())
        return TunnelStatistics(
            rxBytes = reading.received,
            txBytes = reading.sent,
            bypassRxBytes = reading.bypassReceived,
            bypassTxBytes = reading.bypassSent,
            deliveredBytes = reading.sent - reading.selectorSent,
            selectorRxBytes = reading.selectorReceived,
            selectorTxBytes = reading.selectorSent,
            answerWindowSeconds = ANSWER_WINDOW_SECONDS,
            postQuantum = postQuantumCode(core.keyShare()),
            strictSplit = current?.strictSplit?.wire.orEmpty(),
            appBlock = current?.appBlock?.wire.orEmpty(),
            dpiTreated = bypass.treated,
            dpiShort = bypass.short,
            dpiLastShort = bypass.lastShort,
            dpiStages = bypass.stages,
        ).withRefusals(refusals)
    }

    /** Under [counters]. What went out through the interface less what left it past the server, never falling. */
    private fun reading(tags: CounterTags, read: CoreCounters = CoreCounters(core)): CoreReading {
        val raw = read.summed(tags)
        if (tags.inbound.isEmpty()) return raw
        return raw.copy(sent = maxOf(sentFloor, raw.sent).also { sentFloor = it })
    }

    /** A swap that moved a tag between the tunnel, the bypass and neither: each total goes on from where it stood. */
    private fun retag(next: CounterTags) {
        synchronized(counters) {
            if (!coreRunning || tags == next) return
            val read = CoreCounters(core)
            val after = read.summed(next)
            totals.retagged(reading(tags, read), after)
            sentFloor = after.sent
            tags = next
        }
    }

    companion object {
        /** `xray` and `ssxray` share it: two objects would fight over the one core of the process. */
        val shared = EngineSlot<TunnelEngine> { XrayEngine() }
    }
}
