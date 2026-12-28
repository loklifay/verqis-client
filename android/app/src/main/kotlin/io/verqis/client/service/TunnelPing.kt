package io.verqis.client.service

import io.verqis.client.protocol.ProxyProfile
import io.verqis.client.util.Log
import java.io.BufferedInputStream
import java.io.Closeable
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.util.Base64

const val PING_HOST = "www.gstatic.com"
const val PING_PORT = 80
private const val PING_PATH = "/generate_204"
private const val TIMEOUT_MILLIS = 5_000
private const val HEAD_LIMIT = 16 * 1024
private const val LOOPBACK = "127.0.0.1"

/** How a request reaches the tunnel: the app rides its own tunnel, a proxy session has only its port. */
sealed interface PingRoute {
    data object Tunnel : PingRoute

    data class Proxy(val port: Int, val user: String, val password: String) : PingRoute

    companion object {
        fun of(proxy: ProxyProfile?): PingRoute = proxy?.let { Proxy(it.port, it.user, it.password) } ?: Tunnel
    }
}

interface Pinger : Closeable {
    /** Millis, or null when nothing answered in time. Blocks until [close] from another thread ends it. */
    fun sample(): Long?
}

/** Its answers are read through one buffer: it may hold the start of the next answer, which a new buffer would lose. */
private class PingConnection : Closeable {
    val socket = Socket()
    val input: InputStream by lazy { BufferedInputStream(socket.getInputStream()) }

    override fun close() = socket.close()
}

/**
 * The round trip of one request through the tunnel, over a connection kept open between samples.
 * Plain HTTP on purpose: the answer is empty and only its time is read, and TLS would add nothing
 * but its handshake. A fresh connection's first answer counts its handshakes and is not reported.
 */
class TunnelPing(
    private val route: PingRoute,
    private val host: String = PING_HOST,
    private val port: Int = PING_PORT,
    private val nanos: () -> Long = System::nanoTime
) : Pinger {
    @Volatile
    private var connection: PingConnection? = null

    @Volatile
    private var closed = false

    override fun sample(): Long? {
        connection?.let { open ->
            timed(open)?.let { return it }
            drop(open)
        }
        val fresh = connect() ?: return null
        if (timed(fresh) == null) {
            drop(fresh)
            return null
        }
        return timed(fresh) ?: run {
            drop(fresh)
            null
        }
    }

    override fun close() {
        closed = true
        connection?.let(::drop)
    }

    private fun connect(): PingConnection? {
        if (closed) return null
        val opened = PingConnection()
        connection = opened
        return try {
            // A close that came before the connection was named had nothing to close.
            if (closed) throw IOException("Closed")
            opened.socket.soTimeout = TIMEOUT_MILLIS
            when (route) {
                PingRoute.Tunnel -> opened.socket.connect(InetSocketAddress(host, port), TIMEOUT_MILLIS)
                is PingRoute.Proxy -> {
                    opened.socket.connect(InetSocketAddress(LOOPBACK, route.port), TIMEOUT_MILLIS)
                    if (!tunnelled(opened, route)) throw IOException("The proxy refused the connection")
                }
            }
            if (closed) throw IOException("Closed")
            opened
        } catch (e: IOException) {
            drop(opened)
            null
        }
    }

    private fun tunnelled(opened: PingConnection, proxy: PingRoute.Proxy): Boolean {
        val credentials = Base64.getEncoder().encodeToString("${proxy.user}:${proxy.password}".toByteArray())
        opened.socket.getOutputStream().ascii(
            "CONNECT $host:$port HTTP/1.1\r\nHost: $host:$port\r\nProxy-Authorization: Basic $credentials\r\n\r\n"
        )
        val head = Head.read(opened.input) ?: return false
        return head.status in 200..299
    }

    /** Null when the connection broke or the answer left it unusable. */
    private fun timed(open: PingConnection): Long? = try {
        val input = open.input
        val started = nanos()
        open.socket.getOutputStream().ascii("GET $PING_PATH HTTP/1.1\r\nHost: $host\r\nConnection: keep-alive\r\n\r\n")
        val head = Head.read(input)
        val elapsed = (nanos() - started) / 1_000_000
        when {
            head == null -> null
            head.status == 204 || head.length == 0L -> elapsed
            head.length != null && input.skipFully(head.length) -> elapsed
            // Answered, but where the body ends is unknown: the connection is not asked again.
            else -> elapsed.also { drop(open) }
        }
    } catch (e: IOException) {
        null
    }

    private fun drop(open: PingConnection) {
        if (connection === open) connection = null
        try {
            open.close()
        } catch (e: IOException) {
            Log.w(TAG, "The ping connection did not close: ${e.javaClass.simpleName}")
        }
    }

    private fun OutputStream.ascii(text: String) {
        write(text.toByteArray(Charsets.US_ASCII))
        flush()
    }

    private fun InputStream.skipFully(count: Long): Boolean {
        var left = count
        while (left > 0) {
            val skipped = skip(left)
            if (skipped <= 0) {
                if (read() < 0) return false
                left--
            } else {
                left -= skipped
            }
        }
        return true
    }

    private companion object {
        const val TAG = "TunnelPing"
    }
}

/** The status and length of an answer, its head read up to the empty line. */
private class Head(val status: Int, val length: Long?) {
    companion object {
        fun read(input: InputStream): Head? {
            val lines = mutableListOf<String>()
            val line = StringBuilder()
            var total = 0
            while (true) {
                val byte = input.read()
                if (byte < 0 || ++total > HEAD_LIMIT) return null
                if (byte == '\n'.code) {
                    val text = line.toString().trimEnd('\r')
                    line.clear()
                    if (text.isEmpty()) break
                    lines += text
                } else {
                    line.append(byte.toChar())
                }
            }
            val status = lines.firstOrNull()?.split(' ')?.getOrNull(1)?.toIntOrNull() ?: return null
            val length = lines.drop(1).firstNotNullOfOrNull { header ->
                val (name, value) = header.split(':', limit = 2).takeIf { it.size == 2 } ?: return@firstNotNullOfOrNull null
                value.trim().toLongOrNull()?.takeIf { name.trim().equals("Content-Length", ignoreCase = true) }
            }
            return Head(status, length)
        }
    }
}
