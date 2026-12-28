package io.verqis.client

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.SystemClock
import io.verqis.client.util.Log
import java.io.IOException
import java.io.InputStream
import java.net.Inet6Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket
import java.net.UnknownHostException
import java.util.concurrent.ExecutionException
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException

private const val TAG = "LeakProbe"

/** The status line, a few headers and an address. Anything larger is not the echo. */
internal const val LEAK_RESPONSE_LIMIT = 4096

/**
 * The strict split tunnelling self-check (issue amnezia-client#2457). Binds a socket to the tunnel network
 * and reads back the address the far end saw. It runs as this app, so it shows the address that would leak
 * without exercising the guard. The authoritative per-app test stays a bound socket from an excluded app.
 */
object TunnelLeakProbe {

    data class Result(val exitAddress: String?)

    /** Null when no tunnel network is up to bind to, otherwise the probe's outcome within [timeoutMillis] in all. */
    fun run(context: Context, host: String, port: Int, timeoutMillis: Int): Result? {
        val manager = context.getSystemService(ConnectivityManager::class.java) ?: return null
        // Under a tunnel this app is on, its default network is the tunnel itself.
        val tunnel = manager.activeNetwork?.takeIf { network ->
            manager.getNetworkCapabilities(network)
                ?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true
        } ?: return null

        val deadline = SystemClock.elapsedRealtime() + timeoutMillis
        val socket = Socket()
        return try {
            tunnel.bindSocket(socket)
            val target = lookUp(host, deadline) { tunnel.getByName(it) } ?: return Result(null)
            socket.connect(InetSocketAddress(target, port), remaining(deadline))
            socket.getOutputStream().apply {
                write(requestFor(host))
                flush()
            }
            val response = readResponse(socket.getInputStream(), deadline) { socket.soTimeout = it }
            Result(response?.let(::exitAddressOf))
        } catch (e: IOException) {
            Log.w(TAG, "The tunnel-bound probe did not reach the echo: ${e.message}")
            Result(null)
        } finally {
            try {
                socket.close()
            } catch (e: IOException) {
                Log.w(TAG, "The probe's socket did not close: ${e.message}")
            }
        }
    }

    /** A lookup that does not answer by the deadline is left to finish on its own thread, which nothing waits for. */
    internal fun lookUp(host: String, deadline: Long, resolve: (String) -> InetAddress?): InetAddress? {
        val lookup = FutureTask { resolve(host) }
        Thread(lookup, "leak-probe-lookup").apply { isDaemon = true }.start()
        return try {
            lookup.get(remaining(deadline).toLong(), TimeUnit.MILLISECONDS)
        } catch (e: TimeoutException) {
            Log.w(TAG, "The echo's name did not resolve in time")
            null
        } catch (e: ExecutionException) {
            Log.w(TAG, "The echo's name did not resolve: ${e.cause?.javaClass?.simpleName}")
            null
        }
    }

    /** HTTP/1.0, so the body comes whole rather than in chunks, and the server closes after it. */
    private fun requestFor(host: String): ByteArray =
        ("GET / HTTP/1.0\r\n" +
            "Host: $host\r\n" +
            "User-Agent: verqis-leak-probe\r\n" +
            "Connection: close\r\n\r\n").toByteArray(Charsets.US_ASCII)
}

/** Never less than a millisecond: zero means «no timeout» to a socket. */
private fun remaining(deadline: Long): Int =
    (deadline - SystemClock.elapsedRealtime()).coerceIn(1L, Int.MAX_VALUE.toLong()).toInt()

/**
 * Reads to the end of the stream within [deadline] and [LEAK_RESPONSE_LIMIT], null for one that goes past
 * either. [readTimeout] is set before every read, so a server dripping bytes cannot stretch the deadline.
 */
internal fun readResponse(input: InputStream, deadline: Long, readTimeout: (Int) -> Unit): ByteArray? {
    val buffer = ByteArray(LEAK_RESPONSE_LIMIT + 1)
    var length = 0
    while (true) {
        if (SystemClock.elapsedRealtime() >= deadline) return null
        readTimeout(remaining(deadline))
        val read = input.read(buffer, length, buffer.size - length)
        if (read < 0) return buffer.copyOf(length)
        length += read
        if (length > LEAK_RESPONSE_LIMIT) return null
    }
}

/** The echo answers the caller's address as the whole body of a 200. Anything else means no address. */
internal fun exitAddressOf(response: ByteArray): String? {
    val text = response.toString(Charsets.US_ASCII)
    val status = text.substringBefore("\r\n").split(' ')
    if (status.size < 2 || !status[0].startsWith("HTTP/") || status[1] != "200") return null
    val body = text.substringAfter("\r\n\r\n", "").trim()
    return body.takeIf(::isAddressLiteral)
}

/** IPv6 is parsed only once it looks like a literal: a text with a colon never reaches a resolver. */
private fun isAddressLiteral(text: String): Boolean {
    val octets = text.split('.')
    if (octets.size == 4 && octets.all { it.length in 1..3 && it.all(Char::isDigit) && it.toInt() <= 255 }) return true
    if (':' !in text || !text.matches(Regex("[0-9A-Fa-f:.]{2,45}"))) return false
    return try {
        InetAddress.getByName(text) is Inet6Address
    } catch (e: UnknownHostException) {
        false
    }
}
