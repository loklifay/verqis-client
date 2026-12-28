package io.verqis.client.util

import android.content.Context
import android.net.ConnectivityManager
import android.net.ConnectivityManager.NetworkCallback
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkCapabilities.NET_CAPABILITY_INTERNET
import android.net.NetworkCapabilities.NET_CAPABILITY_NOT_METERED
import android.net.NetworkCapabilities.NET_CAPABILITY_NOT_VPN
import android.net.NetworkRequest
import android.os.Build
import android.os.Handler
import io.verqis.client.util.LinkFamilies
import io.verqis.client.util.Log
import io.verqis.client.util.NetworkTransport
import io.verqis.client.util.connectivityManager
import io.verqis.client.util.linkMtu
import io.verqis.client.util.transportOf
import java.net.Inet4Address
import java.net.Inet6Address
import java.util.concurrent.ConcurrentHashMap
import kotlin.LazyThreadSafetyMode.NONE
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeoutOrNull

private const val TAG = "SecondChannel"

/**
 * A held cellular link keeps the radio up, so nothing is held longer than used. A link is named by
 * [Network.getNetworkHandle], never zero, the tunnel's «none». Callbacks arrive on the main thread, and a
 * request the system gives up is asked again as a refused one is. [onLost] says whether it blocked the link.
 */
class SecondChannel(
    private val context: Context,
    private val onHeld: (NetworkTransport) -> Unit,
    private val onAvailable: (Long) -> Unit,
    private val onLost: (channel: Long, blocked: Boolean) -> Unit
) {
    private val networks = ConcurrentHashMap<Long, Link>()

    private var held: NetworkCallback? = null

    /** What was asked for: the request names the transport, so no other kind can answer. */
    var heldTransport: NetworkTransport? = null
        private set

    private val handler: Handler by lazy(NONE) {
        Handler(context.mainLooper)
    }

    private val connectivityManager: ConnectivityManager by lazy(NONE) { context.connectivityManager }

    /** A request the system turned down, asked again by [retry] until [release]. */
    private var refused: Refusal? = null

    private val retry = Runnable {
        val waiting = refused ?: return@Runnable
        refused = null
        register(waiting.transport, waiting.attempt + 1)
    }

    /**
     * Idempotent per transport, as a second registration would hold a second radio. False while the
     * system refuses the request, [onHeld] says when it is registered, a network or not.
     */
    fun hold(transport: NetworkTransport): Boolean {
        if (heldTransport == transport && held != null) return true
        if (refused?.transport == transport) return false
        release()

        Log.d(TAG, "Hold a second channel on $transport")
        return register(transport, attempt = 0)
    }

    private fun register(transport: NetworkTransport, attempt: Int): Boolean {
        val callback = object : NetworkCallback() {
            override fun onAvailable(network: Network) {
                if (held !== this) return
                forgetAllBut(network.networkHandle)
                networks.putIfAbsent(network.networkHandle, Link(network))
            }

            override fun onUnavailable() {
                if (held !== this) return
                val delay = registrationRetryDelay(attempt)
                Log.w(TAG, "The system gave the second channel up, asking again in $delay ms")
                held = null
                heldTransport = null
                forgetAllBut(null)
                refused = Refusal(transport, attempt)
                handler.postDelayed(retry, delay)
            }

            override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) {
                if (held !== this) return
                update(network) { it.copy(capabilities = capabilities) }
            }

            override fun onLinkPropertiesChanged(network: Network, properties: LinkProperties) {
                if (held !== this) return
                update(network) { it.copy(properties = properties) }
            }

            override fun onBlockedStatusChanged(network: Network, blocked: Boolean) {
                if (held !== this) return
                update(network) { it.copy(blocked = blocked) }
            }

            override fun onLost(network: Network) {
                if (held !== this) return
                val handle = network.networkHandle
                val gone = networks.remove(handle) ?: return
                Log.d(TAG, "Second channel lost: $handle")
                if (gone.said?.blocked == false) this@SecondChannel.onLost(handle, false)
            }
        }
        try {
            connectivityManager.requestNetwork(requestFor(transport), callback, handler)
        } catch (e: Exception) {
            val delay = registrationRetryDelay(attempt)
            Log.e(TAG, "The second channel could not be requested, asking again in $delay ms: $e")
            refused = Refusal(transport, attempt)
            handler.postDelayed(retry, delay)
            return false
        }
        held = callback
        heldTransport = transport
        onHeld(transport)
        return true
    }

    fun release() {
        if (refused != null) {
            refused = null
            handler.removeCallbacks(retry)
        }
        val callback = held ?: return
        Log.d(TAG, "Release the second channel")
        held = null
        heldTransport = null
        networks.clear()
        try {
            connectivityManager.unregisterNetworkCallback(callback)
        } catch (e: Exception) {
            Log.e(TAG, "The second channel was already gone: $e")
        }
    }

    private fun forgetAllBut(kept: Long?) {
        for (handle in networks.keys.filter { it != kept }) {
            val gone = networks.remove(handle) ?: continue
            Log.d(TAG, "Second channel left: $handle")
            if (gone.said?.blocked == false) onLost(handle, false)
        }
    }

    /** Says a link once both halves of it are known, and again only when the view of it moves. */
    private fun update(network: Network, change: (Link) -> Link) {
        val handle = network.networkHandle
        val before = networks[handle] ?: Link(network)
        val after = change(before)
        val view = after.view()
        networks[handle] = after.copy(said = view ?: before.said)
        when (newsOf(before.said, view)) {
            LinkNews.NONE -> Unit
            LinkNews.USABLE -> {
                Log.d(TAG, "Second channel usable: $handle, metered: ${view?.metered}, mtu: ${view?.mtu}")
                onAvailable(handle)
            }
            LinkNews.GONE -> {
                Log.d(TAG, "Second channel $handle blocked by the system")
                onLost(handle, true)
            }
        }
    }

    fun bind(descriptor: Int, channel: Long): Boolean {
        val network = networks[channel]?.network ?: return false
        return try {
            network.bindBorrowedSocket(descriptor)
            true
        } catch (e: Exception) {
            Log.e(TAG, "The socket was not tied to $channel: $e")
            false
        }
    }

    /** The held link last said usable, if one still is. */
    fun usable(): Long? = networks.entries.firstOrNull { it.value.said?.blocked == false }?.key

    fun linkMtu(channel: Long): Int = networks[channel]?.said?.mtu ?: 0

    fun families(channel: Long): LinkFamilies = networks[channel]?.said?.families ?: LinkFamilies.ANY

    fun network(channel: Long): Network? = networks[channel]?.network

    /** Duplication doubles what leaves the device, so this drives the warning, and unknown warns. */
    fun metered(channel: Long): Boolean = networks[channel]?.said?.metered ?: true

    /**
     * The interface size is fixed at `establish` and must fit every link the session may cross,
     * so an absent link is asked before the tunnel exists. Asking costs the radio, so callers remember it.
     */
    suspend fun probeLinkMtu(transport: NetworkTransport, timeoutMillis: Long): Int =
        linkMtuBy(transport, timeoutMillis) { request, callback ->
            connectivityManager.requestNetwork(request, callback, handler)
        }

    /**
     * The size of a link of [transport] already up, which a listener hears at once without
     * waking anything, 0 when there is none. Unlike a remembered size it is never another network's.
     */
    suspend fun liveLinkMtu(transport: NetworkTransport, timeoutMillis: Long): Int =
        linkMtuBy(transport, timeoutMillis) { request, callback ->
            connectivityManager.registerNetworkCallback(request, callback, handler)
        }

    private suspend fun linkMtuBy(
        transport: NetworkTransport,
        timeoutMillis: Long,
        ask: (NetworkRequest, NetworkCallback) -> Unit
    ): Int {
        val arrived = CompletableDeferred<LinkProperties>()
        val callback = object : NetworkCallback() {
            override fun onLinkPropertiesChanged(network: Network, properties: LinkProperties) {
                arrived.complete(properties)
            }
        }
        try {
            ask(requestFor(transport), callback)
        } catch (e: Exception) {
            Log.e(TAG, "The size of a $transport link could not be asked for: $e")
            return 0
        }
        return try {
            val properties = withTimeoutOrNull(timeoutMillis) { arrived.await() } ?: return 0
            linkMtu(properties)
        } finally {
            try {
                connectivityManager.unregisterNetworkCallback(callback)
            } catch (e: Exception) {
                Log.e(TAG, "The size probe was already gone: $e")
            }
        }
    }

    private fun requestFor(transport: NetworkTransport) = NetworkRequest.Builder()
        .addCapability(NET_CAPABILITY_INTERNET)
        .addCapability(NET_CAPABILITY_NOT_VPN)
        .addTransportType(transportOf(transport))
        .build()
}

/**
 * Whether a link that came during a session can carry it: the interface was built for
 * [sessionMtu], and a smaller link loses every full packet without a word. An unknown size on
 * either side is taken as fitting, as it was when the session came up.
 */
fun fitsSession(linkMtu: Int, sessionMtu: Int): Boolean =
    linkMtu <= 0 || sessionMtu <= 0 || linkMtu >= sessionMtu

private class Refusal(val transport: NetworkTransport, val attempt: Int)

/** What the service reads of a link. */
internal data class LinkView(
    val metered: Boolean,
    val mtu: Int,
    val blocked: Boolean,
    val families: LinkFamilies = LinkFamilies.ANY
)

internal enum class LinkNews { NONE, USABLE, GONE }

/** A link never said usable is not said gone, and a block on one is news only once. */
internal fun newsOf(said: LinkView?, view: LinkView?): LinkNews = when {
    view == null || view == said -> LinkNews.NONE
    view.blocked -> if (said?.blocked == false) LinkNews.GONE else LinkNews.NONE
    else -> LinkNews.USABLE
}

/**
 * [view] is null until the capabilities and the properties both came, and from Android 10, which
 * closes the first series of callbacks with the block, until the block came too.
 */
internal data class Link(
    val network: Network,
    val capabilities: NetworkCapabilities? = null,
    val properties: LinkProperties? = null,
    val blocked: Boolean? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) null else false,
    val said: LinkView? = null
) {
    fun view(): LinkView? {
        val capabilities = capabilities ?: return null
        val properties = properties ?: return null
        val blocked = blocked ?: return null
        return LinkView(
            metered = !capabilities.hasCapability(NET_CAPABILITY_NOT_METERED),
            mtu = linkMtu(properties),
            blocked = blocked,
            families = familiesOf(properties)
        )
    }
}

/**
 * IPv6 needs a global address and a default route, IPv4 an address or a NAT64 prefix. Below Android 11
 * the prefix is not readable, so IPv4 is taken as carried there: a wrong yes costs one refused offer.
 */
internal fun familiesOf(properties: LinkProperties): LinkFamilies {
    val ipv4 = properties.linkAddresses.any { it.address is Inet4Address } ||
        Build.VERSION.SDK_INT < Build.VERSION_CODES.R ||
        properties.nat64Prefix != null
    val ipv6 = properties.linkAddresses.any { it.address.let { address -> address is Inet6Address && isGlobal(address) } } &&
        properties.routes.any { it.isDefaultRoute && it.destination.address is Inet6Address }
    return LinkFamilies(ipv4, ipv6)
}

/** Neither link-local nor unique-local (`fc00::/7`), which reach no server on the internet. */
private fun isGlobal(address: Inet6Address): Boolean =
    !address.isLinkLocalAddress && !address.isLoopbackAddress &&
        (address.address[0].toInt() and 0xfe) != 0xfc

/** No request means «anything but Wi-Fi», so [NetworkTransport.OTHER] asks for cellular. */
private fun transportOf(transport: NetworkTransport): Int = when (transport) {
    NetworkTransport.WIFI -> NetworkCapabilities.TRANSPORT_WIFI
    NetworkTransport.ETHERNET -> NetworkCapabilities.TRANSPORT_ETHERNET
    NetworkTransport.CELLULAR, NetworkTransport.OTHER -> NetworkCapabilities.TRANSPORT_CELLULAR
}
