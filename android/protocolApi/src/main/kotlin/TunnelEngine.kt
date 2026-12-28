package io.verqis.client.protocol

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Network
import android.os.Build
import android.system.OsConstants
import androidx.annotation.MainThread
import androidx.annotation.WorkerThread
import io.verqis.client.util.AddressFamily
import io.verqis.client.util.Log
import io.verqis.client.util.NO_METERED_CEILING
import io.verqis.client.util.NetworkFingerprint
import io.verqis.client.util.NetworkTransport
import io.verqis.client.util.RouteStep
import io.verqis.client.util.SecondChannelState
import io.verqis.client.util.Subnet
import io.verqis.client.util.activeMtuUnlessVpn
import io.verqis.client.util.carriesIpv4
import io.verqis.client.util.chooseServerAddress
import io.verqis.client.util.connectedSubnets
import io.verqis.client.util.coveringSubnets
import io.verqis.client.util.parseAddress
import java.net.Inet4Address
import java.net.InetAddress
import java.net.UnknownHostException
import kotlin.coroutines.cancellation.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import org.json.JSONObject

private const val TAG = "TunnelEngine"

/** Samsung does not use a resolver the tunnel's routes do not cover. */
private const val ROUTED_RESOLVERS_BRAND = "samsung"

/** Long enough to ask again: one lost datagram does not decide a resolver probe. */
const val RESOLVER_PROBE_TIMEOUT_MS = 4_000

/** Long enough for a second round of the encrypted resolvers before the network's own is asked. */
const val SERVER_LOOKUP_TIMEOUT_MS = 12_000

/** What the service gives [TunnelEngine.reachedWithin]. */
const val REACH_TIMEOUT_MS = 5_000

/** The bindings take 32-bit milliseconds, a longer wait is clamped. */
fun bindingMillis(millis: Long): Int = millis.coerceIn(0L, Int.MAX_VALUE.toLong()).toInt()

/** The application's label from the manifest, which also names the VPN session. */
fun Context.appName(): String = applicationInfo.loadLabel(packageManager).toString()

private fun Context.hasPackage(packageName: String): Boolean = try {
    packageManager.getApplicationInfo(packageName, 0)
    true
} catch (e: PackageManager.NameNotFoundException) {
    false
}

/**
 * What the service tells the engine before every start and re-raise. Written by the service's main
 * thread or its coroutine and read by the engine's threads, so each is visible at once.
 */
class EngineInputs {
    /**
     * Binds an engine's socket to the network of the channel the engine names. The service refuses
     * a channel it no longer holds, so a socket of a channel let go never lands on the next one.
     * Refuses by default: on the default route it would only duplicate traffic.
     */
    @Volatile
    var bindToSecondChannel: (descriptor: Int, channel: Long) -> Boolean = { _, _ -> false }

    /** The port a proxy session opens, read from the session config, refuses where none is asked for. */
    @Volatile
    var proxyProfile: (JSONObject) -> ProxyProfile = { throw RaiseException("The session asks for no proxy port") }

    /** The link under the tunnel, the smaller of two when a second channel is held, 0 is unknown. */
    @Volatile
    var linkMtu: Int = 0

    /** The primary link alone, 0 is the same as [linkMtu]. */
    @Volatile
    var soleLinkMtu: Int = 0

    /** As the service decided it, the engine only turns an offer into what it made of it. */
    @Volatile
    var secondChannel: SecondChannelState = SecondChannelState.OFF

    /** For an engine that looks names up before its tunnel stands. */
    @Volatile
    var underlayResolvers: List<InetAddress> = emptyList()

    /** Asked at every lookup and every dial past the tunnel: once up, the default network is the tunnel. */
    @Volatile
    var underlayNetwork: () -> Network? = { null }

    /** Said on the thread that raises the session, again by every later lookup and interface. */
    @Volatile
    var reached: (SessionStep) -> Unit = {}

    /** Said on an engine thread: its count reached the ceiling of [TunnelEngine.setMeteredCeiling]. */
    @Volatile
    var meteredBudgetSpent: () -> Unit = {}

    /** Said on the judging thread, once per blocked app and session: its first refused flow. */
    @Volatile
    var blockedAppRefused: (String) -> Unit = {}

    /** Blocked apps the service let through on its own, to the wall-clock milliseconds the pause ends at. */
    @Volatile
    var appsLetThrough: Map<String, Long> = emptyMap()

    /** The kind of the network under the tunnel, null while there is none or it is not known. */
    @Volatile
    var underlayTransport: () -> NetworkTransport? = { null }

    /** The encrypted lookup of the server's name, answers nothing by default. */
    @Volatile
    var secureLookup: (String) -> List<InetAddress> = { emptyList() }

    /** The networks last named to the system, null is the default network. */
    @Volatile
    var namedNetworks: () -> Array<Network>? = { null }

    /**
     * What packets were measured to pass with no first hop between, 0 is not measured. Reset before each
     * re-raise, as it belongs to one link.
     */
    @Volatile
    var pathMtu: Int = 0
}

/** The listener of a proxy session as the port profile read it, which refuses one without credentials. */
data class ProxyProfile(val host: String, val port: Int, val user: String, val password: String) {
    val address: String get() = "$host:$port"

    /** Heard by the neighbours of the device too. */
    val shared: Boolean get() = host == EVERY_INTERFACE
}

/**
 * An invitation to a shared proxy port, [until] a wall-clock millisecond or 0 for as long as the session is up.
 * No data class, so its text never carries the credentials.
 */
class ProxyGuest(val id: String, val user: String, val password: String, val until: Long, val localNetwork: Boolean) {
    fun over(now: Long = System.currentTimeMillis()): Boolean = until in 1..now
}

/**
 * What an engine says of a server of the chain its session runs inside: its own size, 0 where it names
 * none, and what a packet of it costs whatever carries it.
 */
data class FirstHop(val mtu: Int, val packetCost: Int)

class KeptOut(val followed: FollowedNetworks, val networks: Set<Subnet>)

/**
 * What a built interface leaves behind, restored whole when it never replaced the running one.
 * [sizedForLink] is the link size an automatic size came from: 0 while unknown, [NOT_BY_LINK] for a measured
 * path, [BY_HAND] for a fixed size. [missingApps] are the listed packages that were not on the device.
 */
data class InterfaceMemo(
    val mtu: Int,
    val soleMtu: Int,
    val keptOut: KeptOut?,
    val hopMtus: List<Int> = emptyList(),
    val sizedForLink: Int = 0,
    val missingApps: Set<String> = emptySet()
) {
    companion object {
        val NONE = InterfaceMemo(0, 0, null)
        const val NOT_BY_LINK = -1
        const val BY_HAND = -2
    }
}

/** The lookups the server's address takes, apart so the rules above them run without a network. */
internal interface NameLookup {
    fun onNetwork(network: Network, host: String): List<InetAddress>
    fun bySystem(host: String): List<InetAddress>
    fun carriesIpv4(context: Context, network: Network): Boolean?
}

private object SystemNameLookup : NameLookup {
    override fun onNetwork(network: Network, host: String) = network.getAllByName(host).toList()
    override fun bySystem(host: String) = InetAddress.getAllByName(host).toList()
    override fun carriesIpv4(context: Context, network: Network) = context.carriesIpv4(network)
}

private class Binding(val context: Context, val state: SessionState, val errors: (EngineFailure) -> Unit)

/**
 * The part every engine shares. An engine object lives for the whole process and serves every
 * session of its family. Optional abilities answer for an engine without them, null is "not known"
 * and differs from "no". The service calls anything that blocks off the main thread.
 */
abstract class TunnelEngine {

    val inputs = EngineInputs()

    @Volatile
    private var binding: Binding? = null

    @Volatile
    var isInitialized: Boolean = false
        private set

    @Volatile
    private var underlayAddresses: List<Subnet> = emptyList()

    private val underlayLock = Any()

    @Volatile
    private var memo = InterfaceMemo.NONE

    internal var nameLookup: NameLookup = SystemNameLookup

    internal var activeLinkMtu: () -> Int = { context.activeMtuUnlessVpn() }

    protected val context: Context get() = bound().context

    protected val state: SessionState get() = bound().state

    private fun bound(): Binding = binding ?: error("The engine is used before its initialization")

    /** Each time replaces what the previous session was given, and runs the engine's own initialization again. */
    fun initialize(context: Context, state: SessionState, errors: (EngineFailure) -> Unit) {
        binding = Binding(context, state, errors)
        onInitialize(context)
        isInitialized = true
    }

    /** [stage] only beside [ErrorCode.TUNNEL_ERROR], [cause] lends its OS error number, never its message. */
    protected fun reportError(
        message: String,
        code: ErrorCode,
        stage: FailureStage? = null,
        cause: Throwable? = null
    ) {
        bound().errors(EngineFailure(message, code, stage, systemErrorOf(cause)))
    }

    /** Taken only while the session is being raised, see [SessionState.announceUp]. */
    protected fun announceUp(): Boolean = state.announceUp()

    /**
     * The addresses of the network under the tunnel, before each start and on every network
     * change. An initialized engine hears of a new list, before that its library is not loaded.
     */
    fun setUnderlayAddresses(addresses: List<Subnet>) {
        val changed = synchronized(underlayLock) {
            if (addresses == underlayAddresses) {
                false
            } else {
                underlayAddresses = addresses.toList()
                true
            }
        }
        if (changed && isInitialized) connectedNetworksChanged()
    }

    /**
     * The resolvers of the network under the tunnel, when [setUnderlayAddresses] is. The same list is
     * news too: two networks often share an address, and an answer of one does not hold on the other.
     */
    fun setUnderlayResolvers(resolvers: List<InetAddress>) {
        inputs.underlayResolvers = resolvers
        if (isInitialized) underlayResolversGiven()
    }

    /** Empty while unknown, and a session started then leads every candidate into the tunnel. */
    val underlaySubnets: Set<Subnet> get() = connectedSubnets(underlayAddresses)

    /** What the `connected` rules match: the followed networks' connected set, else the subnets under the tunnel. */
    fun connectedNetworks(followed: FollowedNetworks?): List<Subnet> =
        followed?.connected(underlaySubnets) ?: underlaySubnets.toList()

    /** One CIDR a line, no trailing newline, as the bindings carry no lists. Empty matches nothing. */
    fun connectedNetworksText(followed: FollowedNetworks?): String = connectedNetworks(followed).joinToString("\n")

    val interfaceMtu: Int get() = memo.mtu

    /** What the interface would take on the primary link alone, for the screen only. */
    val soleInterfaceMtu: Int get() = memo.soleMtu

    /**
     * The sizes the servers of the chain run at, the first to be reached first: each its own, else what
     * the one carrying it leaves, the first the interface's before the chain narrowed it.
     */
    val hopMtus: List<Int> get() = memo.hopMtus

    /** 0 without a chain. */
    val firstHopMtu: Int get() = hopMtus.firstOrNull() ?: 0

    val pathMeasured: Boolean get() = inputs.pathMtu > 0

    /** The link size the interface's size follows, or [InterfaceMemo.NOT_BY_LINK] and [InterfaceMemo.BY_HAND]. */
    val sizedForLink: Int get() = memo.sizedForLink

    /** Taken before an attempt that may never replace the running interface. */
    fun rememberedInterface(): InterfaceMemo = memo

    fun restoreInterface(previous: InterfaceMemo) {
        memo = previous
    }

    /**
     * Configures [builder] from [spec] without establishing it, and remembers the size and the
     * followed networks it left out. The engine's own resolvers replace the config's. A session
     * inside [hops], the first to be reached first, narrows both sizes by what each of them costs.
     */
    fun configure(builder: InterfaceBuilder, spec: InterfaceSpec, vararg hops: FirstHop) {
        builder.setSession(context.appName())
        spec.addresses.forEach { builder.addAddress(it.address, it.prefix) }

        val own = ownResolvers
        val routedResolvers = own.isNotEmpty() || Build.BRAND == ROUTED_RESOLVERS_BRAND
        for (resolver in own.ifEmpty { spec.resolvers }) {
            builder.addDnsServer(resolver)
            if (routedResolvers) builder.addRoute(resolver, AddressFamily.of(resolver).bits)
        }

        val keptOut = spec.followed?.takeIf { spec.routesDecideFollowed }?.let { KeptOut(it, it.keptOut(underlaySubnets)) }
        addRoutes(builder, spec.routes, keptOut?.networks.orEmpty())
        val missingApps = applyApps(builder, spec)

        val chosen = chosenMtu(spec, hops.asList())
        builder.setMtu(chosen.mtu)
        if (spec.allowBothFamilies) {
            builder.allowFamily(OsConstants.AF_INET)
            builder.allowFamily(OsConstants.AF_INET6)
        }
        builder.setBlocking(spec.blocking)
        builder.setUnderlyingNetworks(inputs.namedNetworks())
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) builder.setMetered(false)
        memo = InterfaceMemo(chosen.mtu, chosen.soleMtu, keptOut, chosen.hopMtus, chosen.sizedForLink, missingApps)
    }

    /** The size a userspace stack takes where a proxy session has no interface. */
    fun chooseMtuWithoutInterface(spec: InterfaceSpec, vararg hops: FirstHop): Int {
        val chosen = chosenMtu(spec, hops.asList())
        memo = InterfaceMemo(chosen.mtu, chosen.mtu, null, chosen.hopMtus, chosen.sizedForLink)
        return chosen.mtu
    }

    /**
     * Whether the network under the tunnel now asks to leave other followed networks out than the
     * interface does, so the interface is to be rebuilt.
     */
    open fun localNetworksMoved(): Boolean {
        val keptOut = memo.keptOut ?: return false
        return keptOut.followed.keptOut(underlaySubnets) != keptOut.networks
    }

    /** Whether an app the interface was built without is on the device now, so its list is short of it. */
    fun missingAppArrived(): Boolean = memo.missingApps.any { context.hasPackage(it) }

    /** An app installed again keeps its uid at times, and is new again all the same. */
    fun packageAdded(packageName: String) {
        appSession()?.guard?.forgetInstall(packageName)
    }

    fun missesApp(packageName: String): Boolean = packageName in memo.missingApps

    /** Whether the interface is to be rebuilt: the local networks moved, or a missing app arrived. */
    fun interfaceOutdated(): Boolean = localNetworksMoved() || missingAppArrived()

    /**
     * Establishes [builder] and hands its raw descriptor to an engine that takes one. The old session
     * is lowered in [beforeHandoff] only, with the new interface up, so a failed `establish` leaves it running.
     * Once detached the descriptor is the engine's, so what may still fail goes in [prepare]. Callers serialize builds.
     */
    fun handOff(
        builder: InterfaceBuilder,
        failurePrefix: String,
        beforeHandoff: () -> Unit,
        prepare: () -> Unit = {},
        take: (Int) -> Unit,
    ) {
        val descriptor = builder.establish()
            ?: throw RaiseException("The system built no interface: consent is missing or was revoked")
        inputs.reached(SessionStep.INTERFACE)
        descriptor.use {
            beforeHandoff()
            try {
                prepare()
                take(it.detachFd())
            } catch (e: Exception) {
                throw RaiseException("$failurePrefix: ${e.message}", e)
            }
        }
    }

    /** The first of [resolveServerAddresses]. */
    @WorkerThread
    fun resolveServer(host: String): InetAddress = resolveServerAddresses(host).first()

    /**
     * Every address of [host], the family the network under the tunnel carries first. Asks encrypted
     * resolvers, then that network, as the system would ask through a running tunnel.
     * Throws [UnknownHostException] where nothing answered.
     */
    @WorkerThread
    fun resolveServerAddresses(host: String): List<InetAddress> {
        val secure = try {
            inputs.secureLookup(host)
        } catch (e: CancellationException) {
            throw e
        } catch (e: InterruptedException) {
            throw e
        } catch (e: Exception) {
            Log.w(TAG, "The encrypted lookup of the server failed: ${e.javaClass.simpleName}")
            emptyList()
        }
        val network = inputs.underlayNetwork()
        val found = secure.ifEmpty { if (network != null) nameLookup.onNetwork(network, host) else nameLookup.bySystem(host) }
        if (found.isEmpty()) throw UnknownHostException("The server's name did not resolve")
        val preferred = chooseServerAddress(found, network?.let { nameLookup.carriesIpv4(context, it) })
        val (first, other) = found.partition { (it is Inet4Address) == (preferred is Inet4Address) }
        inputs.reached(SessionStep.RESOLVED)
        return first + other
    }

    protected abstract fun onInitialize(context: Context)

    /** Nothing up is an empty snapshot. Called every second off the main thread, so no long locks. */
    protected abstract fun sample(): TunnelStatistics

    fun statistics(): TunnelStatistics = sample().settled()

    /** Fails with a [TunnelFailure], announces the session up through [announceUp] once it is. */
    abstract suspend fun startTunnel(config: JSONObject, builder: InterfaceBuilder, protect: (Int) -> Boolean)

    /**
     * Safe with nothing up, midway through a start, and after a start that failed. Ends by writing
     * disconnected: the service waits five seconds for it.
     */
    abstract fun stop()

    /** On the last config with a new builder, with no config kept a [SessionException]. */
    abstract suspend fun restartTunnel(builder: InterfaceBuilder, protect: (Int) -> Boolean)

    open suspend fun startProxy(config: JSONObject, protect: (Int) -> Boolean) {
        throw RaiseException("The engine has no proxy mode")
    }

    open suspend fun restartProxy(protect: (Int) -> Boolean) {
        throw SessionException("The engine has no proxy mode")
    }

    /** `address:port` as bound, empty while there is no port. */
    open val proxyAddress: String get() = ""

    /** The clients holding a flow on the port, -1 where the engine does not count. */
    open val proxyClients: Int get() = -1

    /** The invitations in force, null where the session's port takes none. */
    open val proxyGuests: List<ProxyGuest>? get() = null

    /** False where the port refused [guest] or takes none. */
    @WorkerThread
    open fun admitProxyGuest(guest: ProxyGuest): Boolean = false

    /** Closes what the guest has open. False where nobody of that [id] is let in. */
    @WorkerThread
    open fun revokeProxyGuest(id: String): Boolean = false

    open val isSystemTunnel: Boolean get() = false

    /**
     * The system's consent screen for the profile [config] needs, or null where consent is already
     * given or none is needed. Fails with a [CodedException], may decrypt certificates.
     */
    @WorkerThread
    open fun profileConsent(config: JSONObject): Intent? = null

    /** A `VpnManager` event that came through `startService`. */
    open fun onSystemEvent(event: Intent) {}

    /** Takes over a session the system holds without this process, without waiting on anything. */
    @MainThread
    open fun adoptSystemSession(): Boolean = false

    /** False for a session up from the start, whose answer shows only in bytes coming back. */
    open val hasHandshake: Boolean get() = true

    /** Whether a request went through the session within [timeoutMillis], null is not known. */
    @WorkerThread
    fun reachedWithin(timeoutMillis: Long): Boolean? = answeredWithin(bindingMillis(timeoutMillis))

    protected open fun answeredWithin(timeoutMillis: Int): Boolean? = null

    open fun wakeAfterSleep() {}

    /** Raises the session on a new socket without touching the interface. */
    open fun rebindSocket() {}

    /** Reads again what is reachable past the tunnel after a network change. */
    open fun refreshBypassReach() {}

    /**
     * The network under the tunnel is now the one of [fingerprint], or unknown where null. Said once
     * the session is up and after every refresh of what is reachable past the tunnel.
     */
    @WorkerThread
    open fun underlayNetworkIs(fingerprint: NetworkFingerprint?) {}

    /** [network] 0 is none. */
    open fun setSecondChannel(network: Long, metered: Boolean) {}

    /**
     * Where [TunnelStatistics.meteredSecondChannelBytes] is to stop: past it the engine sends
     * nothing more over a metered second channel. [NO_METERED_CEILING] for none.
     */
    open fun setMeteredCeiling(ceiling: Long) {}

    /** Asked before the start, of the config the session is about to run. */
    open fun takesSecondChannel(config: JSONObject): Boolean = false

    open val channelsInUse: Int get() = 1

    open fun retrySecondChannel() {}

    open fun setHopBand(band: HopBand) {}

    open fun setTrafficCover(cover: TrafficCover) {}

    /** Null forgets every learned name. */
    open fun forgetBypassName(name: String?) {}

    /**
     * How the session routes [name] resolved to [addresses], as the engine's JSON, null is not
     * known. An address that is not a literal fails with an [IllegalArgumentException] for Dart.
     * With an [app], the answer also says what the session does with that app's flows.
     */
    @WorkerThread
    fun explainRoute(name: String, addresses: List<String>, app: String? = null): String? {
        val parsed = addresses.map { text ->
            try {
                parseAddress(text.trim())
            } catch (e: UnknownHostException) {
                throw IllegalArgumentException("An address to explain the route by is not an IP literal", e)
            }
        }
        val answer = explainRouteOf(name, parsed) ?: return null
        if (app.isNullOrEmpty()) return answer
        val route = appSession()?.let { AppRoute.of(app, it, context.packageManager) } ?: AppRoute.Unjudged
        return JSONObject(answer).put("app", route.toJson()).toString()
    }

    protected open fun explainRouteOf(name: String, addresses: List<InetAddress>): String? = null

    /** Null for an engine that keeps no interface of its own, which tells no app apart. */
    protected open fun appSession(): AppSession? = null

    /** A new session's count of refused flows, which tells the service of each blocked app's first. */
    protected fun newRefusals(): OwnerRefusals = OwnerRefusals { inputs.blockedAppRefused(it) }

    /** The pauses of the session [config] raises, joined with those the service gave on its own. */
    protected fun newPauses(config: JSONObject): AppPauses = AppPauses({ inputs.appsLetThrough }).also { it.take(config) }

    /**
     * Blocks up to [RESOLVER_PROBE_TIMEOUT_MS], an address that is not a literal is not known.
     * [datagram] insists on UDP, which an engine asking over a stream skips.
     */
    @WorkerThread
    fun resolverAnswers(resolver: String, datagram: Boolean = false): Boolean? =
        literalOrNull(resolver)?.let { resolverAnswersAt(it, datagram) }

    protected open fun resolverAnswersAt(resolver: InetAddress, datagram: Boolean): Boolean? = null

    /**
     * At which stage [resolver] fails over [transport], as the JSON of the verdict, null is not
     * known. Asks twice, each time for up to [RESOLVER_PROBE_TIMEOUT_MS].
     */
    @WorkerThread
    fun checkResolver(resolver: String, transport: String): String? =
        literalOrNull(resolver)?.let { resolverCheckedAt(it, transport) }

    protected open fun resolverCheckedAt(resolver: InetAddress, transport: String): String? = null

    /** Newest first, from memory, null is not known, unlike an empty list. */
    @WorkerThread
    open fun recentNames(): List<String>? = null

    /**
     * What [resolver] answers for [name] through the session, as the JSON of one side, null is not
     * known. Blocks up to [RESOLVER_PROBE_TIMEOUT_MS].
     */
    @WorkerThread
    fun askThroughTunnel(name: String, resolver: String): String? =
        literalOrNull(resolver)?.let { askedThroughTunnel(name, it) }

    protected open fun askedThroughTunnel(name: String, resolver: InetAddress): String? = null

    /** Named to the system instead of the config's, each with a route of its own. */
    open val ownResolvers: List<InetAddress> get() = emptyList()

    /** Rebuilds the interface on the config the session already parsed, false changes nothing. */
    open suspend fun rebuildInterface(builder: InterfaceBuilder, protect: (Int) -> Boolean): Boolean = false

    /**
     * Runs [config] in place of the running one, whole or not at all, and says how. The engine
     * tells the kinds of change apart itself, by the keys only it reads, and takes a builder from
     * [builders] for each interface it establishes.
     */
    open suspend fun applyConfig(config: JSONObject, builders: () -> InterfaceBuilder, protect: (Int) -> Boolean): LiveAnswer =
        LiveAnswer.waits(LiveWait.ENGINE)

    open fun connectedNetworksChanged() {}

    open fun underlayResolversGiven() {}

    /**
     * The [EngineInputs.pathMtu] of a path narrower than the interface, 0 needs no rebuild. Cancelling stops
     * the measurement.
     */
    open suspend fun pathNarrowerThanInterface(): Int = 0

    /** An engine that measures must stop on this, or a re-raise waits out the whole range. */
    open fun stopMeasuring() {}

    /**
     * Runs the blocking [block] off the caller's thread. A cancellation calls [stop], which is to
     * make [block] return, and is thrown on once it has.
     */
    protected suspend fun <T> stoppable(stop: () -> Unit, block: () -> T): T = coroutineScope {
        val work = async(Dispatchers.IO) { block() }
        try {
            work.await()
        } catch (e: CancellationException) {
            stop()
            throw e
        }
    }

    private class ChosenMtu(val mtu: Int, val soleMtu: Int, val hopMtus: List<Int>, val sizedForLink: Int)

    /**
     * Each packet of a session inside [hops] travels whole inside one of the last, and each of those inside one
     * of the hop before. A hop that names no size grows past the link's where what it carries needs it to.
     */
    private fun chosenMtu(spec: InterfaceSpec, hops: List<FirstHop>): ChosenMtu {
        val outerCost = hops.firstOrNull()?.packetCost ?: spec.packetCost
        val (mtu, soleMtu) = if (spec.mtu > 0) {
            spec.mtu to spec.mtu
        } else {
            val sole = inputs.soleLinkMtu.takeIf { it > 0 } ?: inputs.linkMtu
            automaticMtu(spec, inputs.linkMtu, outerCost) to automaticMtu(spec, sole, outerCost)
        }
        val sizedForLink = when {
            spec.mtu > 0 -> InterfaceMemo.BY_HAND
            inputs.pathMtu > 0 -> InterfaceMemo.NOT_BY_LINK
            else -> (inputs.linkMtu.takeIf { it > 0 } ?: activeLinkMtu()).coerceAtLeast(0)
        }
        if (hops.isEmpty()) return ChosenMtu(mtu, soleMtu, emptyList(), sizedForLink)
        val measured = sizedForLink == InterfaceMemo.NOT_BY_LINK
        // The system refuses an IPv6 address on a smaller interface.
        val least = if (spec.hasIpv6Address) IPV6_MINIMUM_MTU else IPV4_MINIMUM_MTU
        fun narrowed(size: Int): Int {
            // A measured path is what the innermost packet passes, plus the cost of every hop.
            val path = if (measured) size - hops.sumOf { it.packetCost } else size
            val last = hops.drop(1).fold(hops.first().mtu.takeIf { it > 0 } ?: size.takeUnless { measured }) { outer, hop ->
                hop.mtu.takeIf { it > 0 } ?: outer?.minus(hop.packetCost)
            }
            val inner = if (last == null) path else minOf(path, last - spec.packetCost)
            return inner.coerceAtLeast(minOf(size, least))
        }
        val inner = narrowed(mtu)
        return ChosenMtu(inner, narrowed(soleMtu), hopsHolding(inner + spec.packetCost, hops, mtu), sizedForLink)
    }

    /** The sizes [hops] run at for the last to carry packets of [needed], the first starting from [size]. */
    private fun hopsHolding(needed: Int, hops: List<FirstHop>, size: Int): List<Int> {
        var least = needed
        var left = size - hops.drop(1).sumOf { it.packetCost }
        return hops.asReversed().map { hop ->
            val taken = hop.mtu.takeIf { it > 0 } ?: maxOf(left, least)
            least = taken + hop.packetCost
            left += hop.packetCost
            taken
        }.asReversed()
    }

    /** A measured path stands as it is, with no ceiling or floor: it is what packets do pass. */
    private fun automaticMtu(spec: InterfaceSpec, link: Int, packetCost: Int): Int {
        val path = inputs.pathMtu
        return if (path > 0) path else sizeOverLink(link, packetCost, spec.hasIpv6Address)
    }

    /**
     * The sizes of WireGuard [hops], the first to be reached first, under a session that is a stream: the
     * stream fits any, so only the hops' own packets count.
     */
    protected fun streamHopMtus(hops: List<InterfaceSpec>): List<Int> {
        val first = hops.firstOrNull() ?: return emptyList()
        val outer = if (first.mtu > 0) first.mtu else sizeOverLink(inputs.linkMtu, first.packetCost, first.hasIpv6Address)
        return hops.drop(1).runningFold(outer) { carrying, hop -> if (hop.mtu > 0) hop.mtu else carrying - hop.packetCost }
    }

    private fun sizeOverLink(link: Int, packetCost: Int, carriesIpv6: Boolean): Int {
        val linkMtu = link.takeIf { it > 0 } ?: activeLinkMtu()
        if (linkMtu <= 0) {
            Log.d(TAG, "The link's MTU is unknown, the size is $UNKNOWN_LINK_MTU")
            return UNKNOWN_LINK_MTU
        }
        return estimatedMtu(linkMtu, packetCost, carriesIpv6)
    }

    private fun literalOrNull(text: String): InetAddress? =
        try {
            parseAddress(text.trim())
        } catch (e: UnknownHostException) {
            Log.d(TAG, "An address asked about is not an IP literal")
            null
        }

    private fun addRoutes(builder: InterfaceBuilder, routes: List<RouteStep>, keptOut: Set<Subnet>) {
        val excluding = canExcludeRoutes()
        val steps = when {
            keptOut.isEmpty() -> routes
            excluding -> (routes + keptOut.map { RouteStep(it, include = false) }).distinct()
            else -> coveringSubnets(routes + keptOut.map { RouteStep(it, include = false) }).map { RouteStep(it, include = true) }
        }
        for (step in steps) {
            val network = step.subnet.masked
            when {
                step.include -> builder.addRoute(network.address, network.prefix)
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU -> builder.excludeRoute(network.address, network.prefix)
                else -> {
                    Log.e(TAG, "An excluded route reached an interface below Android 13")
                    error("An excluded route reached an interface below Android 13")
                }
            }
        }
    }
}
