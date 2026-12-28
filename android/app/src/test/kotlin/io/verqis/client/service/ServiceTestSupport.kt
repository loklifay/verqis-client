package io.verqis.client.service

import android.content.Context
import android.content.Intent
import android.net.LinkAddress
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.RouteInfo
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.Message
import android.os.Messenger
import io.verqis.client.AwgService
import io.verqis.client.XrayService
import io.verqis.client.awg.XrayDoor
import io.verqis.client.protocol.HopBand
import io.verqis.client.protocol.InterfaceBuilder
import io.verqis.client.protocol.InterfaceMemo
import io.verqis.client.protocol.LiveAnswer
import io.verqis.client.protocol.ProxyGuest
import io.verqis.client.protocol.RaiseException
import io.verqis.client.protocol.TunnelEngine
import io.verqis.client.protocol.TunnelState
import io.verqis.client.protocol.TrafficCover
import io.verqis.client.protocol.TunnelStatistics
import io.verqis.client.util.ConfigHandoff
import io.verqis.client.util.NetworkFingerprint
import io.verqis.client.util.RecordRevision
import io.verqis.client.util.RecordUnavailableException
import io.verqis.client.util.parseAddress
import io.verqis.client.xray.CancellableProbe
import io.verqis.client.xray.XrayEngine
import io.verqis.client.wireguard.RaisedHop
import java.io.Closeable
import java.net.InetAddress
import java.time.Duration
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ConcurrentLinkedQueue
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import org.json.JSONObject
import org.junit.Assert.fail
import org.robolectric.Robolectric
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ServiceController
import org.robolectric.shadows.ShadowNetwork
import org.robolectric.util.ReflectionHelpers
import org.robolectric.util.ReflectionHelpers.ClassParameter

internal const val DEFAULT_CONFIG = """{"protocol":"awg","description":"Test"}"""

/** Holds a thread until opened, open by default. */
internal class Gate {
    @Volatile
    private var latch: CountDownLatch? = null
    val entered = AtomicInteger()

    fun close() {
        latch = CountDownLatch(1)
    }

    fun open() {
        latch?.countDown()
        latch = null
    }

    fun pass() {
        entered.incrementAndGet()
        latch?.await(20, TimeUnit.SECONDS)
    }
}

/** An engine that raises nothing, what it does is set and read by the test. */
internal class FakeEngine(private val system: Boolean = false) : TunnelEngine() {
    @Volatile var announces = true
    @Volatile var restartFails = true

    /** Off for a far end that answers no handshake of a restart. */
    @Volatile var restartAnnounces = true
    @Volatile var pathNarrower = 0
    @Volatile var localMoved = false

    /** Off for an engine that rebuilds no interface in place, as XRay. */
    @Volatile var rebuildsInPlace = true
    val rebuildRefusals = AtomicInteger()
    @Volatile var handshake = true
    @Volatile var channels = 1
    @Volatile var room = false
    @Volatile var sample = TunnelStatistics.EMPTY

    /** Asked for each sample in place of [sample] where set. */
    @Volatile var sampler: (() -> TunnelStatistics)? = null
    @Volatile var reached: Boolean? = null
    @Volatile var throughTunnel: String? = null
    @Volatile var startFailure: Exception? = null

    /** The description of the only config [startFailure] refuses, null for every one. */
    @Volatile var startRefused: String? = null
    @Volatile var applyAnswer = LiveAnswer.TAKEN
    @Volatile var adopts = false

    /** An adopted session already carrying, as the system reports one it holds up. */
    @Volatile var adoptsUp = false
    @Volatile var proxy = ""

    /** Passed at the end of a start, after the session is announced where [announces] is on. */
    val startGate = Gate()
    val stopGate = Gate()
    val restartGate = Gate()
    val applyGate = Gate()
    val rebuildGate = Gate()
    val commandGate = Gate()
    val measureGate = Gate()

    /** Answered by the measurements of the path in turn, ahead of [pathNarrower]. */
    val pathAnswers = ConcurrentLinkedQueue<Int>()

    val initializations = AtomicInteger()
    val starts = AtomicInteger()
    val stops = AtomicInteger()
    val tunnelRestarts = AtomicInteger()
    val proxyRestarts = AtomicInteger()
    val rebuilds = AtomicInteger()
    val applies = AtomicInteger()
    val probes = AtomicInteger()

    /** How many times the health watch read the statistics. */
    val sampled = AtomicInteger()
    val calls = CopyOnWriteArrayList<String>()
    val ceilings = CopyOnWriteArrayList<Long>()
    val events = CopyOnWriteArrayList<Intent>()
    val startNames = CopyOnWriteArrayList<String>()
    val startConfigs = CopyOnWriteArrayList<JSONObject>()
    val appliedConfigs = CopyOnWriteArrayList<JSONObject>()

    @Volatile var resolversAtStart: List<InetAddress> = emptyList()
    @Volatile var askedPastTunnelBeforeAnswer = false

    /** Set by the past-tunnel lookup of [FakeDependencies]. */
    @Volatile var pastTunnelAsked: CountDownLatch = CountDownLatch(1)

    fun reset() {
        announces = true
        restartFails = true
        restartAnnounces = true
        pathNarrower = 0
        localMoved = false
        rebuildsInPlace = true
        handshake = true
        channels = 1
        room = false
        sample = TunnelStatistics.EMPTY
        sampler = null
        reached = null
        throughTunnel = null
        startFailure = null
        startRefused = null
        applyAnswer = LiveAnswer.TAKEN
        adopts = false
        adoptsUp = false
        proxy = ""
        proxyGuests = null
        listOf(startGate, stopGate, restartGate, applyGate, rebuildGate, commandGate, measureGate).forEach { it.open(); it.entered.set(0) }
        pathAnswers.clear()
        listOf(initializations, starts, stops, tunnelRestarts, proxyRestarts, rebuilds, rebuildRefusals, applies, probes, sampled).forEach { it.set(0) }
        calls.clear()
        ceilings.clear()
        events.clear()
        startNames.clear()
        startConfigs.clear()
        appliedConfigs.clear()
        resolversAtStart = emptyList()
        askedPastTunnelBeforeAnswer = false
        pastTunnelAsked = CountDownLatch(1)
        inputs.pathMtu = 0
        restoreInterface(InterfaceMemo.NONE)
        inputs.secondChannel = io.verqis.client.util.SecondChannelState.OFF
    }

    override fun onInitialize(context: Context) {
        initializations.incrementAndGet()
    }

    override fun sample(): TunnelStatistics {
        sampled.incrementAndGet()
        return sampler?.invoke() ?: sample
    }

    private fun started(config: JSONObject) {
        startNames += config.optString("description")
        startConfigs += config
        calls += "start ${config.optString("description")}"
        resolversAtStart = inputs.underlayResolvers
        starts.incrementAndGet()
        startFailure?.takeIf { startRefused == null || startRefused == config.optString("description") }?.let { throw it }
        if (announces) announceUp()
        startGate.pass()
    }

    override suspend fun startTunnel(config: JSONObject, builder: InterfaceBuilder, protect: (Int) -> Boolean) = started(config)

    override suspend fun startProxy(config: JSONObject, protect: (Int) -> Boolean) = started(config)

    override fun stop() {
        stops.incrementAndGet()
        stopGate.pass()
        state.set(TunnelState.DISCONNECTED)
    }

    override suspend fun restartTunnel(builder: InterfaceBuilder, protect: (Int) -> Boolean) {
        tunnelRestarts.incrementAndGet()
        restartGate.pass()
        if (restartFails) throw RaiseException("The fake engine does not raise again")
        tookMissingApps()
        if (restartAnnounces) announceUp()
    }

    override suspend fun restartProxy(protect: (Int) -> Boolean) {
        proxyRestarts.incrementAndGet()
        announceUp()
    }

    override val proxyAddress: String get() = proxy

    @Volatile var callers = 2

    override val proxyClients: Int get() = if (proxy.isEmpty()) -1 else callers

    override var proxyGuests: List<ProxyGuest>? = null

    override fun admitProxyGuest(guest: ProxyGuest): Boolean {
        proxyGuests = proxyGuests?.plus(guest) ?: return false
        return true
    }

    override fun revokeProxyGuest(id: String): Boolean {
        val held = proxyGuests.orEmpty()
        proxyGuests = held.filterNot { it.id == id }
        return proxyGuests != held
    }

    override val isSystemTunnel: Boolean get() = system

    override fun onSystemEvent(event: Intent) {
        events += event
    }

    override fun adoptSystemSession(): Boolean {
        if (adopts && adoptsUp) {
            state.set(TunnelState.CONNECTING)
            announceUp()
        }
        return adopts
    }

    /** The far end answers a session that was left waiting for it. */
    fun handshakeArrives() {
        announceUp()
    }

    override val hasHandshake: Boolean get() = handshake

    override fun answeredWithin(timeoutMillis: Int): Boolean? {
        probes.incrementAndGet()
        return reached
    }

    override fun wakeAfterSleep() {
        calls += "wakeAfterSleep"
    }

    override fun rebindSocket() {
        calls += "rebindSocket"
    }

    override fun refreshBypassReach() {
        calls += "refreshBypassReach"
    }

    override fun setSecondChannel(network: Long, metered: Boolean) {
        commandGate.pass()
        calls += "setSecondChannel($network,$metered)"
    }

    override fun setHopBand(band: HopBand) {
        commandGate.pass()
        calls += "setHopBand(${band.from}-${band.to})"
    }

    override fun setTrafficCover(cover: TrafficCover) {
        calls += "setTrafficCover(${cover.mode})"
    }

    override fun setMeteredCeiling(ceiling: Long) {
        ceilings += ceiling
    }

    override fun takesSecondChannel(config: JSONObject): Boolean = room

    override val channelsInUse: Int get() = channels

    override fun explainRouteOf(name: String, addresses: List<InetAddress>): String? = """{"route":"tunnel"}"""

    override fun resolverAnswersAt(resolver: InetAddress, datagram: Boolean): Boolean? = true

    override fun resolverCheckedAt(resolver: InetAddress, transport: String): String? = """{"stage":"$transport"}"""

    override fun recentNames(): List<String>? = listOf("example.com")

    override fun askedThroughTunnel(name: String, resolver: InetAddress): String? {
        askedPastTunnelBeforeAnswer = pastTunnelAsked.await(5, TimeUnit.SECONDS)
        calls += "askThroughTunnel"
        return throughTunnel
    }

    override fun localNetworksMoved(): Boolean = localMoved

    override suspend fun rebuildInterface(builder: InterfaceBuilder, protect: (Int) -> Boolean): Boolean {
        rebuilds.incrementAndGet()
        rebuildGate.pass()
        if (rebuildRefusals.getAndUpdate { maxOf(it - 1, 0) } > 0) throw RaiseException("The system built no interface")
        if (!rebuildsInPlace) return false
        tookMissingApps()
        return true
    }

    /** A new interface lists the apps installed since, as `configure` does. */
    private fun tookMissingApps() {
        restoreInterface(rememberedInterface().copy(missingApps = emptySet()))
    }

    override suspend fun applyConfig(config: JSONObject, builders: () -> InterfaceBuilder, protect: (Int) -> Boolean): LiveAnswer {
        applies.incrementAndGet()
        appliedConfigs += config
        applyGate.pass()
        return applyAnswer
    }

    override suspend fun pathNarrowerThanInterface(): Int {
        measureGate.pass()
        return pathAnswers.poll() ?: pathNarrower
    }
}

/** The engines of the process, substituted once before their first use, as a slot allows. */
internal object Engines {
    val awg: FakeEngine by lazy { FakeEngine().also { TunnelFamily.AWG.slot.substitute(it) } }
    val xray: FakeEngine by lazy { FakeEngine().also { XrayEngine.shared.substitute(it) } }
    val ikev2: FakeEngine by lazy { FakeEngine(system = true).also { TunnelFamily.IKEV2.slot.substitute(it) } }

    fun resetAll() {
        awg.reset()
        xray.reset()
        ikev2.reset()
    }
}

internal class MemoryRecord(initial: String = "") : ConfigRecord {
    @Volatile var document = ConfigDocument(KeptConfig(initial, ""))

    /** Set, the record is there but does not open, as a keystore that is not ready. */
    @Volatile var unreadable = false
    val reads = AtomicInteger()

    /** Set, a config of no known start. */
    var text: String
        get() = document.accepted.text
        set(value) {
            document = ConfigDocument(KeptConfig(value, ""))
        }

    override fun read(): ConfigDocument {
        reads.incrementAndGet()
        if (unreadable) throw RecordUnavailableException(IllegalStateException("The keystore is not ready"))
        return document
    }

    override fun revision(): RecordRevision = RecordRevision(0, System.nanoTime())

    override fun write(document: ConfigDocument, revision: RecordRevision): Boolean {
        this.document = document
        return true
    }
}

/** Seals nothing, a test hands a config over by name and reads what a service handed on. */
internal class MemoryHandoff : ConfigHandoff {
    val configs = ConcurrentHashMap<String, String>()

    /** As a keystore that cannot seal now. */
    @Volatile var refuses = false
    val sealGate = Gate()

    override fun put(config: String): String? {
        sealGate.pass()
        return if (refuses) null else UUID.randomUUID().toString().also { configs[it] = config }
    }

    override fun read(name: String): String? = configs[name]

    override fun drop(name: String) {
        configs.remove(name)
    }
}

/** Runs until [finish]: a cancel is only recorded, so a probe can answer after it as the core may. */
internal class FakeProbe : CancellableProbe {
    private val finished = CountDownLatch(1)
    @Volatile private var answers = ""
    @Volatile var cancelled = false
    @Volatile var closed = false

    /** The doors and the document of a look at a server, null for a probe of pages. */
    @Volatile var reached: Pair<List<String>, String>? = null

    override fun run(documents: List<String>, timeoutMillis: Int, atOnce: Int, freezeHost: String): String {
        check(finished.await(10, TimeUnit.SECONDS)) { "The probe was never finished" }
        return answers
    }

    override fun reach(doors: List<String>, document: String, timeoutMillis: Int): String {
        reached = doors to document
        return run(listOf(document), timeoutMillis, 1, "")
    }

    override fun cancel() {
        cancelled = true
    }

    override fun close() {
        closed = true
    }

    fun finish(answers: String) {
        this.answers = answers
        finished.countDown()
    }
}

internal class FakeDependencies : TunnelDependencies {
    val record = MemoryRecord()
    val handoff = MemoryHandoff()
    val locations = CopyOnWriteArrayList<String>()
    val externalStates = CopyOnWriteArrayList<TunnelState>()
    val ikev2Removals = AtomicInteger()
    val ikev2Stops = AtomicInteger()
    val stateWrites = AtomicInteger()

    /** Passed inside every write of the state file, so a test can hold one. */
    val externalGate = Gate()
    @Volatile var pastTunnelAnswer = """{"answers":["192.0.2.80"]}"""
    @Volatile var pastTunnelResolver: String? = null
    val probes = CopyOnWriteArrayList<FakeProbe>()
    val pingers = CopyOnWriteArrayList<FakePinger>()

    /** What every ping answers, null is silence. */
    @Volatile var pingMillis: Long? = 42L

    override fun localEngine(): TunnelEngine = FakeEngine()

    override fun ikev2Engine(): TunnelEngine = Engines.ikev2

    override fun xrayDoor(context: Context): XrayDoor = object : XrayDoor {
        override fun open(document: String, beneath: List<RaisedHop>, protect: (Int) -> Boolean) {}
        override fun close() {}
    }

    override fun startLocation(context: Context, point: LocationPoint) {
        locations += "start ${point.latitude},${point.longitude}"
    }

    override fun stopLocation(context: Context) {
        locations += "stop"
    }

    override fun stateWritten(context: Context) {
        stateWrites.incrementAndGet()
    }

    override fun externalState(context: Context, state: TunnelState) {
        externalGate.pass()
        externalStates += state
    }

    override fun removeIkev2Profile(context: Context) {
        ikev2Removals.incrementAndGet()
    }

    override fun stopIkev2Profile(context: Context) {
        ikev2Stops.incrementAndGet()
    }

    override val lastConfig: ConfigRecord get() = record

    override val configHandoff: ConfigHandoff get() = handoff

    override fun lookupPastTunnel(name: String, resolver: String, protect: (Int) -> Boolean): String {
        pastTunnelResolver = resolver
        Engines.awg.pastTunnelAsked.countDown()
        Engines.xray.pastTunnelAsked.countDown()
        return pastTunnelAnswer
    }

    override fun xrayProbe(context: Context): CancellableProbe = FakeProbe().also { probes += it }

    /** Set, the far end says nothing: a ping waits until it is closed. */
    @Volatile var pingsSilent = false

    override fun pinger(route: PingRoute): Pinger = FakePinger(route, pingsSilent) { pingMillis }.also { pingers += it }
}

internal class FakePinger(val route: PingRoute, private val silent: Boolean, private val answer: () -> Long?) : Pinger {
    private val ended = CountDownLatch(1)
    val closed: Boolean get() = ended.count == 0L
    @Volatile var sampling = false

    override fun sample(): Long? {
        if (!silent) return answer()
        sampling = true
        ended.await(20, TimeUnit.SECONDS)
        sampling = false
        return null
    }

    override fun close() = ended.countDown()
}

/** One message the service sent, copied: the framework recycles the original. */
internal class Received(val what: Int, val data: Bundle) {
    val event: ServiceEvent? get() = ServiceEvent.of(what)
}

internal fun idle() = shadowOf(Looper.getMainLooper()).idle()

internal fun advance(millis: Long) = shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(millis))

/** Runs the main looper until [condition] holds, background threads run in real time meanwhile. [state] goes into the failure. */
internal fun waitUntil(
    what: String,
    timeoutMillis: Long = 10_000,
    state: (() -> String)? = null,
    condition: () -> Boolean,
) {
    val end = System.currentTimeMillis() + timeoutMillis
    while (System.currentTimeMillis() < end) {
        idle()
        if (condition()) return
        Thread.sleep(5)
    }
    idle()
    if (!condition()) fail("Timed out waiting for $what" + (state?.let { ": ${it()}" } ?: ""))
}

/**
 * Keeps the main thread from what comes to it next, as one busy with a frame, until [condition] holds. Background
 * work that waits for the main thread never meets it, and the hold lets go by itself.
 */
internal fun holdMainUntil(condition: () -> Boolean) {
    val end = System.currentTimeMillis() + 500
    while (!condition() && System.currentTimeMillis() < end) Thread.sleep(5)
}

/** Lets background work that was not expected to change anything run, then idles. */
internal fun settle(millis: Long = 200) {
    val end = System.currentTimeMillis() + millis
    while (System.currentTimeMillis() < end) {
        idle()
        Thread.sleep(5)
    }
    idle()
}

/** A service built the way the system builds it, bound by a client named as the screen. */
internal class Harness<S : TunnelService>(serviceClass: Class<S>, bind: Boolean = true, register: Boolean = true) {
    val controller: ServiceController<S> = Robolectric.buildService(serviceClass).create()
    val service: S = controller.get()
    val received = CopyOnWriteArrayList<Received>()
    val client = Messenger(Handler(Looper.getMainLooper()) { message ->
        received += Received(message.what, Bundle(message.data))
        true
    })
    val channel: Messenger? = if (bind) service.onBind(Intent())?.let(::Messenger) else null

    @Volatile
    var killed = false

    init {
        service.killProcess = { killed = true }
        if (register) send(ServiceAction.REGISTER_CLIENT, Bundle().apply { putString(ChannelKeys.CLIENT_NAME, ChannelKeys.SCREEN_CLIENT) })
    }

    val state: TunnelState get() = service.sessionState

    fun send(action: ServiceAction, data: Bundle = Bundle(), replyTo: Messenger? = client) {
        queue(action, data, replyTo)
        idle()
    }

    /** Left in the queue of the main thread, for what the service does with several messages in a row. */
    fun queue(action: ServiceAction, data: Bundle = Bundle(), replyTo: Messenger? = client) {
        val target = checkNotNull(channel) { "The harness did not bind" }
        target.send(Message.obtain(null, action.ordinal).also {
            it.data = data
            it.replyTo = replyTo
        })
    }

    fun connect(config: String? = DEFAULT_CONFIG, byHand: Boolean = false) =
        send(ServiceAction.CONNECT, Bundle().apply {
            config?.let { putString(ChannelKeys.VPN_CONFIG, it) }
            putBoolean(ChannelKeys.BY_HAND, byHand)
        })

    fun disconnect(switching: Boolean = false) =
        send(ServiceAction.DISCONNECT, Bundle().apply { putBoolean(ChannelKeys.SWITCHING, switching) })

    /** Names the network under the tunnel to the watcher, as the system would. */
    fun network(network: Network, capabilities: NetworkCapabilities = capabilities(), link: LinkProperties = linkProperties()) {
        service.underlay.deliver(network, capabilities, link)
        idle()
    }

    /**
     * Moves the session and waits out the reconnect a second move in a row takes: a server judged during
     * it raises the session anew instead of changing it live.
     */
    fun arrive(network: Network, capabilities: NetworkCapabilities, link: LinkProperties) {
        this.network(network, capabilities, link)
        waitUntil("the session on the new network") { state == TunnelState.CONNECTED && lastStatus() == TunnelState.CONNECTED }
    }

    fun connectAndWait(config: String = DEFAULT_CONFIG, network: Network = NETWORK_ONE, link: LinkProperties = linkProperties()) {
        connect(config)
        this.network(network, link = link)
        waitUntil("connected") { state == TunnelState.CONNECTED && lastStatus() == TunnelState.CONNECTED }
    }

    /** What the client heard last, which trails the service's own state by a turn of the main thread. */
    fun lastStatus(): TunnelState? = statuses().lastOrNull()?.let(TunnelState::of)

    fun events(event: ServiceEvent): List<Bundle> = received.filter { it.event == event }.map { it.data }

    fun statuses(): List<Bundle> = received.filter { it.event == ServiceEvent.STATUS_CHANGED }.map { it.data }

    fun errors(): List<String> = events(ServiceEvent.ERROR).map { it.getString(ChannelKeys.ERROR_CODE).orEmpty() }

    fun destroy() {
        controller.destroy()
        idle()
    }
}

internal fun awgHarness(bind: Boolean = true, register: Boolean = true) = Harness(AwgService::class.java, bind, register)

internal fun xrayHarness(bind: Boolean = true, register: Boolean = true) = Harness(XrayService::class.java, bind, register)

internal val NETWORK_ONE: Network = ShadowNetwork.newInstance(1)
internal val NETWORK_TWO: Network = ShadowNetwork.newInstance(2)
internal val NETWORK_THREE: Network = ShadowNetwork.newInstance(3)

/** The setters below are hidden from the SDK, not from the tests' framework. */
internal fun linkProperties(
    address: String = "192.168.1.10/24",
    mtu: Int = 1500,
    resolvers: List<String> = listOf("192.168.1.1"),
    gateway: String? = null
): LinkProperties {
    val properties = LinkProperties()
    val linkAddress = ReflectionHelpers.callConstructor(LinkAddress::class.java, ClassParameter.from(String::class.java, address))
    call(properties, "addLinkAddress", ClassParameter.from(LinkAddress::class.java, linkAddress))
    resolvers.forEach { call(properties, "addDnsServer", ClassParameter.from(InetAddress::class.java, parseAddress(it))) }
    gateway?.let {
        val route = ReflectionHelpers.callConstructor(RouteInfo::class.java, ClassParameter.from(InetAddress::class.java, parseAddress(it)))
        call(properties, "addRoute", ClassParameter.from(RouteInfo::class.java, route))
    }
    call(properties, "setMtu", ClassParameter.from(Int::class.java, mtu))
    return properties
}

internal fun capabilities(
    validated: Boolean = true,
    portal: Boolean = false,
    wifi: Boolean = true,
    cellular: Boolean = false,
    metered: Boolean = false
): NetworkCapabilities {
    val built = NetworkCapabilities()
    val added = buildList {
        add(NetworkCapabilities.NET_CAPABILITY_INTERNET)
        add(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
        if (validated) add(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
        if (portal) add(NetworkCapabilities.NET_CAPABILITY_CAPTIVE_PORTAL)
        if (!metered) add(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
    }
    added.forEach { call(built, "addCapability", ClassParameter.from(Int::class.java, it)) }
    if (wifi) call(built, "addTransportType", ClassParameter.from(Int::class.java, NetworkCapabilities.TRANSPORT_WIFI))
    if (cellular) call(built, "addTransportType", ClassParameter.from(Int::class.java, NetworkCapabilities.TRANSPORT_CELLULAR))
    return built
}

/** The fingerprint the service reads off a Wi-Fi network built by [linkProperties] with [gateway]. */
internal fun wifiFingerprint(subnet: String = "192.168.1.0/24", gateway: String? = null) =
    NetworkFingerprint(io.verqis.client.util.NetworkTransport.WIFI, subnet, gateway)

internal fun fingerprintEntry(fingerprint: NetworkFingerprint): JSONObject = JSONObject()
    .put("transport", fingerprint.transport.name.lowercase())
    .apply {
        fingerprint.subnet?.let { put("subnet", it) }
        fingerprint.gateway?.let { put("gateway", it) }
    }

internal class Holding : Closeable {
    @Volatile var closed = false

    override fun close() {
        closed = true
    }
}

private fun call(target: Any, method: String, vararg arguments: ClassParameter<*>) {
    ReflectionHelpers.callInstanceMethod<Any?>(target, method, *arguments)
}
