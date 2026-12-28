package io.verqis.client.util

import android.content.Context
import android.net.ConnectivityManager
import android.net.ConnectivityManager.NetworkCallback
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.annotation.VisibleForTesting
import java.net.Inet4Address
import java.net.InetAddress
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull

private const val SETTLE_WITHOUT_VALIDATION_MILLIS = 5_000L
private const val LINK_CHANGE_WINDOW_MILLIS = 1_000L
private const val LINK_CHANGE_MOST_MILLIS = 3_000L
private const val REGISTER_ATTEMPTS = 300
private const val REGISTER_RETRY_MILLIS = 1_000L
private const val TRANSIENT_REGISTRATION_FAILURE = "Package android does not belong to"

/** From Q a network's first burst ends with its blocked status, and a link before it may still turn out closed. */
private val ACCESS_REPORTED_UPFRONT = Build.VERSION.SDK_INT < Build.VERSION_CODES.Q

/** [SUBNETS] is a new prefix length over the same addresses, or another of them first: either is a new fingerprint. */
enum class NetworkChange { MOVED, MTU, SUBNETS, RESOLVERS }

interface UnderlayListener {
    /** Never empty, [NetworkChange.MOVED] comes alone as it stands for every other change. */
    fun onNetworkChange(changes: Set<NetworkChange>)

    /** Far earlier and more often than a change: for a second path and for a session's clocks. */
    fun onLinkHealth(carrying: Boolean)

    /** The first network settled since [UnderlayWatcher.bind]: the tunnel already stands on it. */
    fun onFirstNetwork()
}

/** One consistent moment of the network under the tunnel, never the tunnel itself. */
class UnderlaySnapshot internal constructor(
    val network: Network?,
    val capabilities: NetworkCapabilities?,
    val linkProperties: LinkProperties?,
    /** Zero until the link is known. */
    val linkMtu: Int,
    /** Closed to this app by the system: nothing of the tunnel's passes. */
    val blocked: Boolean = false,
    internal val accessReported: Boolean = true,
    val closures: Int = 0
) {
    val hasNetwork: Boolean get() = network != null
    val hasLink: Boolean get() = network != null && linkProperties != null
    val resolvers: List<InetAddress> get() = linkProperties?.dnsServers.orEmpty()
    val families: LinkFamilies? get() = linkProperties?.let(::familiesOf)

    /** Not masked: these narrow the bypass of the local network. */
    val addresses: List<Subnet>
        get() = linkProperties?.linkAddresses.orEmpty().map { Subnet.of(it.address, it.prefixLength) }

    internal companion object {
        val EMPTY = UnderlaySnapshot(null, null, null, 0)
    }
}

/** What a change of the same network is judged by: content, as the system repeats unchanged links. */
private data class LinkShape(
    val ipv4Addresses: Set<InetAddress>,
    val ipv6Networks: Set<List<Byte>>,
    val gateways: Set<InetAddress>,
    val subnets: Set<Subnet>,
    /** In order: the first address and gateway of a family name the network, so a new order is a new network. */
    val fingerprint: NetworkFingerprint?,
    val mtu: Int,
    val resolvers: List<InetAddress>
) {
    fun changesFrom(previous: LinkShape): Set<NetworkChange> {
        if (ipv4Addresses != previous.ipv4Addresses ||
            ipv6Networks != previous.ipv6Networks ||
            gateways != previous.gateways
        ) {
            return setOf(NetworkChange.MOVED)
        }
        return buildSet {
            if (mtu != previous.mtu) add(NetworkChange.MTU)
            if (subnets != previous.subnets || fingerprint != previous.fingerprint) add(NetworkChange.SUBNETS)
            if (resolvers != previous.resolvers) add(NetworkChange.RESOLVERS)
        }
    }

    companion object {
        /** IPv6 by its /64: temporary addresses change daily inside it without moving the session. */
        fun of(properties: LinkProperties, mtu: Int): LinkShape {
            val addresses = properties.linkAddresses.map { it.address }
            val subnets = properties.linkAddresses.map { Subnet.of(it.address, it.prefixLength) }
            return LinkShape(
                ipv4Addresses = addresses.filterIsInstance<Inet4Address>().toSet(),
                ipv6Networks = addresses
                    .filter { it !is Inet4Address && !it.isLoopbackAddress && !it.isLinkLocalAddress }
                    .map { it.address.copyOf(8).toList() }
                    .toSet(),
                gateways = properties.routes.filter { it.isDefaultRoute }.mapNotNull { it.gateway }.toSet(),
                subnets = connectedSubnets(subnets),
                fingerprint = fingerprintOf(NetworkTransport.OTHER, subnets, defaultGatewaysOf(properties)),
                mtu = mtu,
                resolvers = properties.dnsServers
            )
        }
    }
}

internal interface UnderlayRegistrar {
    val retriesTransientFailure: Boolean
    fun register(callback: NetworkCallback, handler: Handler)
    fun unregister(callback: NetworkCallback)
    fun reportUnreachable(network: Network)
}

private class SystemRegistrar(context: Context) : UnderlayRegistrar {
    private val manager: ConnectivityManager = context.connectivityManager

    // The default request excludes VPNs, so this can never be the tunnel.
    private val request = NetworkRequest.Builder()
        .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
        .build()

    override val retriesTransientFailure: Boolean = Build.VERSION.SDK_INT < Build.VERSION_CODES.S

    override fun register(callback: NetworkCallback, handler: Handler) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            manager.registerBestMatchingNetworkCallback(request, callback, handler)
        } else {
            manager.requestNetwork(request, callback, handler)
        }
    }

    override fun unregister(callback: NetworkCallback) = manager.unregisterNetworkCallback(callback)

    override fun reportUnreachable(network: Network) = manager.reportNetworkConnectivity(network, false)
}

/**
 * Watches the physical network the tunnel stands on and turns the system's burst of events into a
 * few signals. [bind], [unbind] and every event belong on the main thread, state is read from any
 * thread through [snapshot]. The manager's getters are not called, they race the next event.
 */
class UnderlayWatcher internal constructor(
    private val registrar: UnderlayRegistrar,
    private val listener: UnderlayListener,
    private val mtuOf: (LinkProperties) -> Int
) {
    constructor(context: Context, listener: UnderlayListener) : this(SystemRegistrar(context), listener, ::linkMtu)

    private val handler = Handler(Looper.getMainLooper())
    private val published = MutableStateFlow(UnderlaySnapshot.EMPTY)
    private val binding = Mutex()

    @Volatile
    private var registered = false

    private var network: Network? = null
    private var capabilities: NetworkCapabilities? = null
    private var linkProperties: LinkProperties? = null
    private var linkMtu = 0
    private var settled = false
    private var everValidated = false
    private var waitExpired = false

    private var blocked = false
    private var closures = 0
    private var accessReported = ACCESS_REPORTED_UPFRONT
    private var settledShape: LinkShape? = null

    /** A window gathers a burst of link events, repeats do not stretch it and nothing stretches it past its most. */
    private var windowOpenedAt = 0L
    private var windowShape: LinkShape? = null
    private var carrying = false
    private var firstNetworkSeen = false

    private val settleTimer = Runnable(::onSettleTimer)
    private val linkWindow = Runnable(::judgeLink)

    /**
     * For tests: Robolectric does not invoke a registered callback. The object the system would
     * invoke, as a public seam a test can drive directly.
     */
    @VisibleForTesting
    val networkCallback: NetworkCallback = object : NetworkCallback() {
        override fun onCapabilitiesChanged(network: Network, networkCapabilities: NetworkCapabilities) =
            onCapabilities(network, networkCapabilities)

        override fun onLinkPropertiesChanged(network: Network, linkProperties: LinkProperties) =
            onLink(network, linkProperties)

        override fun onBlockedStatusChanged(network: Network, blocked: Boolean) = onBlocked(network, blocked)

        override fun onLosing(network: Network, maxMsToLive: Int) {
            if (network == this@UnderlayWatcher.network) setCarrying(false)
        }

        override fun onLost(network: Network) {
            if (network != this@UnderlayWatcher.network) return
            setCarrying(false)
            forgetNetwork()
            publish()
        }
    }

    /** For tests: a network's capabilities, its link and, once per network, its open access, as the system would. */
    @VisibleForTesting
    fun deliver(network: Network, capabilities: NetworkCapabilities, linkProperties: LinkProperties) {
        val fresh = network != this.network || !accessReported
        networkCallback.onCapabilitiesChanged(network, capabilities)
        networkCallback.onLinkPropertiesChanged(network, linkProperties)
        if (fresh) onBlocked(network, false)
    }

    fun snapshot(): UnderlaySnapshot = published.value

    /** Idempotent, including against a bind still waiting between attempts. */
    suspend fun bind() {
        binding.withLock {
            if (registered) return
            var attempt = 1
            while (true) {
                try {
                    registrar.register(networkCallback, handler)
                    break
                } catch (e: SecurityException) {
                    val transient = registrar.retriesTransientFailure &&
                        e.message.orEmpty().startsWith(TRANSIENT_REGISTRATION_FAILURE)
                    if (!transient || attempt >= REGISTER_ATTEMPTS) throw e
                }
                attempt++
                delay(REGISTER_RETRY_MILLIS)
            }
            registered = true
        }
    }

    /** Forgets everything without a word, so the next bind sees a first network again. */
    fun unbind() {
        if (!registered) return
        registered = false
        registrar.unregister(networkCallback)
        forgetNetwork()
        carrying = false
        firstNetworkSeen = false
        publish()
    }

    /** Whether a network with a known link appeared within [timeoutMillis], settling is not needed. */
    suspend fun awaitNetwork(timeoutMillis: Long): Boolean =
        withTimeoutOrNull(timeoutMillis) { published.first { it.hasLink } } != null

    /** Until a network with a known link is open to this app. Validation is not awaited, a portal never brings it. */
    suspend fun awaitOpenNetwork() {
        published.first { it.hasLink && it.accessReported && !it.blocked }
    }

    /** The system does not recheck a network that stays validated unless asked. */
    fun requestRecheck() {
        published.value.network?.let(registrar::reportUnreachable)
    }

    private fun onCapabilities(eventNetwork: Network, eventCapabilities: NetworkCapabilities) {
        accept(eventNetwork)
        capabilities = eventCapabilities
        publish()
        val validated = eventCapabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
        if (validated) everValidated = true
        // The change comes before the health of the same event: the change itself lifts a pause.
        settleIfReady()
        // A network never validated says nothing: where the probe is cut the pause would be forever.
        if (everValidated && accessReported) setCarrying(validated && !blocked)
    }

    private fun onBlocked(eventNetwork: Network, value: Boolean) {
        if (eventNetwork != network) return
        if (value && !blocked) closures++
        blocked = value
        accessReported = true
        publish()
        settleIfReady()
        val validated = capabilities?.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) == true
        if (value) setCarrying(false) else if (if (everValidated) validated else waitExpired) setCarrying(true)
    }

    private fun onLink(eventNetwork: Network, eventProperties: LinkProperties) {
        accept(eventNetwork)
        linkProperties = eventProperties
        linkMtu = mtuOf(eventProperties)
        publish()
        if (settled) gather(LinkShape.of(eventProperties, linkMtu)) else settleIfReady()
    }

    private fun gather(shape: LinkShape) {
        val now = SystemClock.uptimeMillis()
        if (windowOpenedAt == 0L) {
            if (shape == settledShape) return
            windowOpenedAt = now
        } else if (shape == windowShape) {
            return
        }
        windowShape = shape
        handler.removeCallbacks(linkWindow)
        handler.postAtTime(linkWindow, minOf(now + LINK_CHANGE_WINDOW_MILLIS, windowOpenedAt + LINK_CHANGE_MOST_MILLIS))
    }

    private fun accept(candidate: Network) {
        if (candidate == network) return
        forgetNetwork()
        network = candidate
        handler.postDelayed(settleTimer, SETTLE_WITHOUT_VALIDATION_MILLIS)
    }

    /** Where the probe is cut `VALIDATED` never comes and the network would never count otherwise. */
    private fun onSettleTimer() {
        if (settled) return
        waitExpired = true
        // An unvalidated network replacing a lost one lifts the pause the loss left.
        setCarrying(!blocked)
        settleIfReady()
    }

    private fun settleIfReady() {
        // The first burst ends with the access, and a move told before it would be answered on a closed network.
        if (settled || !accessReported || !(everValidated || waitExpired)) return
        val properties = linkProperties ?: return
        settled = true
        handler.removeCallbacks(settleTimer)
        settledShape = LinkShape.of(properties, linkMtu)
        if (firstNetworkSeen) {
            listener.onNetworkChange(setOf(NetworkChange.MOVED))
        } else {
            firstNetworkSeen = true
            listener.onFirstNetwork()
        }
    }

    private fun judgeLink() {
        val shape = windowShape ?: return
        windowOpenedAt = 0L
        windowShape = null
        val previous = settledShape ?: return
        val changes = shape.changesFrom(previous)
        if (changes.isEmpty()) return
        settledShape = shape
        listener.onNetworkChange(changes)
    }

    private fun setCarrying(value: Boolean) {
        if (carrying == value) return
        carrying = value
        listener.onLinkHealth(value)
    }

    private fun forgetNetwork() {
        network = null
        capabilities = null
        linkProperties = null
        linkMtu = 0
        settled = false
        everValidated = false
        waitExpired = false
        blocked = false
        accessReported = ACCESS_REPORTED_UPFRONT
        settledShape = null
        windowOpenedAt = 0L
        windowShape = null
        handler.removeCallbacks(settleTimer)
        handler.removeCallbacks(linkWindow)
    }

    private fun publish() {
        published.value = UnderlaySnapshot(network, capabilities, linkProperties, linkMtu, blocked, accessReported, closures)
    }
}
