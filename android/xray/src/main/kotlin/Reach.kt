package io.verqis.client.xray

import io.verqis.client.util.Log
import java.io.Closeable
import java.io.IOException
import java.net.InetAddress
import java.net.SocketException
import java.util.concurrent.Executors
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit.MILLISECONDS
import java.util.concurrent.TimeUnit.NANOSECONDS
import java.util.concurrent.TimeoutException
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.concurrent.thread

private const val TAG = "XrayReach"

/** An address gets a round trip before the next is dialled too, as on the desktop. */
internal const val REACH_STAGGER_MILLIS = 250L

/** The bound on the start path, which the person who pressed connect waits on. */
internal const val REACH_BUDGET_MILLIS = 3_000L

/** The servers probed together, which bounds the sockets open, as on the desktop. */
internal const val REACH_AT_ONCE = 16

/**
 * What [choose] answers for each of [names] and what [lookup] found for it, [REACH_AT_ONCE] at a
 * time within one [budgetMillis]. Only the first name is waited for whole, a later one still
 * looking up at the deadline answers [TimeoutException] (lookups cannot be cancelled below API 29).
 */
internal fun <L, T> eachWithin(
    names: List<String>,
    budgetMillis: Long = REACH_BUDGET_MILLIS,
    lookup: (String) -> L,
    choose: (String, L, Long) -> T,
): List<Result<T>> {
    if (names.isEmpty()) return emptyList()
    val deadline = System.nanoTime() + budgetMillis * 1_000_000
    val pool = Executors.newFixedThreadPool(minOf(REACH_AT_ONCE, names.size)) { task ->
        Thread(task, "xray-reach").apply { isDaemon = true }
    }
    val looked = names.map { AtomicBoolean() }
    try {
        val answers = names.mapIndexed { index, name ->
            pool.submit<Result<T>> {
                runCatching {
                    val found = lookup(name)
                    looked[index].set(true)
                    choose(name, found, ((deadline - System.nanoTime()) / 1_000_000).coerceAtLeast(0))
                }
            }
        }
        return answers.mapIndexed { index, answer ->
            if (index == 0) return@mapIndexed answer.get()
            try {
                answer.get((deadline - System.nanoTime()).coerceAtLeast(0), NANOSECONDS)
            } catch (e: TimeoutException) {
                if (looked[index].get()) answer.get() else Result.failure(e)
            }
        }
    } finally {
        pool.shutdownNow()
    }
}

/**
 * The first address and then the families in turn, each in its own order, as the desktop's
 * `race.Interleaved` orders them: a resolver hands them over grouped, and a silent group would hold
 * the other family back a stagger per address.
 */
internal fun interleaved(addresses: List<InetAddress>): List<InetAddress> {
    val firstFamily = addresses.firstOrNull()?.javaClass ?: return emptyList()
    val (first, other) = addresses.partition { it.javaClass == firstFamily }
    return (0 until maxOf(first.size, other.size)).flatMap { listOfNotNull(first.getOrNull(it), other.getOrNull(it)) }
}

/** The sockets one choice of an address dials with. Closing it closes each, one that comes later included. */
internal class Dials : AutoCloseable {
    private val open = mutableSetOf<Closeable>()
    private var closed = false

    /** Hands [socket] to [use] and closes it after, or under [use] once the choice is over. */
    fun <S : Closeable, R> hold(socket: S, use: (S) -> R): R = socket.use {
        synchronized(open) {
            if (closed) throw SocketException("The choice of an address is over")
            open += socket
        }
        try {
            use(socket)
        } finally {
            synchronized(open) { open -= socket }
        }
    }

    override fun close() {
        val left = synchronized(open) {
            closed = true
            open.toList()
        }
        for (socket in left) {
            try {
                socket.close()
            } catch (e: IOException) {
                Log.w(TAG, "A probe's socket did not close: ${e.javaClass.simpleName}")
            }
        }
    }
}

/**
 * The first of [candidates] that [connects] within [budgetMillis], the families taken in turn, each
 * tried [staggerMillis] after the one before, or at once when every earlier one failed, null when
 * none did. [connects] gets what is left of the budget as its timeout, and loses its sockets with the choice.
 */
internal fun firstConnecting(
    candidates: List<InetAddress>,
    staggerMillis: Long = REACH_STAGGER_MILLIS,
    budgetMillis: Long = REACH_BUDGET_MILLIS,
    connects: Dials.(InetAddress, Int) -> Boolean,
): InetAddress? {
    val ordered = interleaved(candidates)
    val deadline = System.nanoTime() + budgetMillis * 1_000_000
    fun left(): Long = (deadline - System.nanoTime()) / 1_000_000
    val answers = LinkedBlockingQueue<Pair<InetAddress, Boolean>>()
    var started = 0
    var failed = 0
    val dials = Dials()
    fun startNext() {
        val address = ordered[started++]
        val timeout = left().coerceAtLeast(1).toInt()
        thread(isDaemon = true, name = "xray-reach") {
            answers.put(address to runCatching { dials.connects(address, timeout) }.getOrDefault(false))
        }
    }

    dials.use {
        startNext()
        while (true) {
            val left = left()
            if (left <= 0) return null
            val answer = answers.poll(if (started < ordered.size) minOf(left, staggerMillis) else left, MILLISECONDS)
            when {
                answer == null -> if (started < ordered.size) startNext()
                answer.second -> return answer.first
                ++failed == started -> if (started < ordered.size) startNext() else return null
            }
        }
    }
}
