package io.verqis.client.awg

import android.net.DnsResolver
import android.net.Network
import android.os.Build
import android.os.CancellationSignal
import io.verqis.client.util.bindBorrowedSocket
import io.verqis.client.util.Log
import java.net.InetAddress
import java.net.UnknownHostException
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ExecutionException
import io.verqis.client.engines.awgrouter.Awgrouter
import io.verqis.client.engines.awgrouter.Logger
import io.verqis.client.engines.awgrouter.ProbeNetwork
import io.verqis.client.engines.awgrouter.StrategyProbe

private const val TAG = "StrategySearch"

/**
 * Runs in the app process, whose own sockets go through any tunnel that is up, so every socket
 * of a search is tied to the network under it and names are asked of that network.
 * The engine loads on the first search.
 */
class StrategySearch(
    private val underlying: () -> Network?,
    private val attached: (handle: Long) -> Network?,
    private val log: (String) -> Unit
) {

    private val probe = lazy {
        StrategyProbe(Logger { message -> log(message) }, SearchNetwork(underlying, attached))
    }

    /** The handle a search holds: the network under any tunnel now, null where there is none. */
    fun pin(): Long? = underlying()?.networkHandle

    /** A search on [network] that ends [budgetMillis] from now, the run every later call names. */
    fun begin(network: Long, budgetMillis: Int): Long = engine { begin(network, budgetMillis) }

    /** [candidates] is a JSON array of strategy documents, each address gets [timeoutMillis], the call [budgetMillis]. */
    fun run(
        run: Long,
        name: String,
        candidates: String,
        timeoutMillis: Int,
        firstOnly: Boolean,
        budgetMillis: Int
    ): String = engine { run(run, name, candidates, timeoutMillis, firstOnly, budgetMillis) }

    /** One QUIC Initial for [name], answered with the engine's JSON. */
    fun quic(run: Long, name: String, timeoutMillis: Int): String = engine { tryQUIC(run, name, timeoutMillis) }

    fun beginTelegram(network: Long): Long = begin(network, Awgrouter.TelegramCheckMillis)

    /** Every Telegram datacenter through the relay's [endpoints] on the network of [run]: the engine's JSON. */
    fun telegram(run: Long, endpoints: String): String = engine { checkTelegram(run, endpoints) }

    fun end(run: Long) {
        if (probe.isInitialized()) probe.value.end(run)
    }

    fun stop() {
        if (probe.isInitialized()) probe.value.stop()
    }

    private fun <T> engine(call: StrategyProbe.() -> T): T = try {
        probe.value.call()
    } catch (e: LinkageError) {
        throw IllegalStateException(
            "The traffic classifier is missing from this build: ${e.message}"
        )
    }
}

/** Sockets go to the held network while it is attached. [current] tells the engine the device moved. */
private class SearchNetwork(
    private val underlying: () -> Network?,
    private val attached: (Long) -> Network?
) : ProbeNetwork {

    override fun current(): Long = underlying()?.networkHandle ?: 0L

    override fun protect(network: Long, descriptor: Int): Boolean {
        val held = attached(network) ?: return false
        return try {
            held.bindBorrowedSocket(descriptor)
            true
        } catch (e: Exception) {
            Log.w(TAG, "A search socket was not tied to the network: $e")
            false
        }
    }

    private val lookups = Lookups()

    override fun resolve(network: Long, name: String, query: Long): String {
        val lookup = lookups.begin(query) ?: throw UnknownHostException("the lookup was called off")
        val held = attached(network) ?: throw UnknownHostException("the network the search began on is gone")
        val addresses = askResolver(held, name, lookup) ?: held.getAllByName(name).toList()
        return addresses.joinToString("\n") { it.hostAddress.orEmpty() }
    }

    override fun cancel(query: Long) {
        lookups.end(query)
    }

    /** Null before Android 10, whose lookups cannot be called off. */
    private fun askResolver(network: Network, name: String, lookup: Lookup): List<InetAddress>? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        @Suppress("DEPRECATION")
        DnsResolver.getInstance().query(
            network, name, DnsResolver.FLAG_EMPTY, Runnable::run, lookup.signal,
            object : DnsResolver.Callback<List<InetAddress>> {
                override fun onAnswer(answer: List<InetAddress>, rcode: Int) {
                    lookup.answer.complete(answer)
                }

                override fun onError(error: DnsResolver.DnsException) {
                    lookup.answer.completeExceptionally(UnknownHostException("the resolver failed: ${error.code}"))
                }
            }
        )
        return try {
            lookup.answer.get()
        } catch (e: ExecutionException) {
            throw e.cause ?: e
        }
    }
}

/**
 * The lookups of a search by query. The engine ends every query once, whether its lookup answered,
 * is running or has yet to begin, so an end that finds nothing is kept for the lookup to find,
 * which then does not begin.
 */
internal class Lookups {
    private val byQuery = ConcurrentHashMap<Long, Lookup>()

    /** The lookup of [query], null where it was ended already. */
    fun begin(query: Long): Lookup? {
        val lookup = Lookup()
        if (byQuery.putIfAbsent(query, lookup) == null) return lookup
        byQuery.remove(query)
        return null
    }

    fun end(query: Long) {
        var ended: Lookup? = null
        byQuery.compute(query) { _, lookup ->
            ended = lookup
            if (lookup == null) Lookup() else null
        }
        ended?.callOff()
    }

    val held: Int get() = byQuery.size
}

/** A cancelled query never calls back, so calling it off answers the thread that waits for it. */
internal class Lookup {
    val signal = CancellationSignal()
    val answer = CompletableFuture<List<InetAddress>>()

    fun callOff() {
        if (answer.completeExceptionally(UnknownHostException("the lookup was called off"))) signal.cancel()
    }
}
