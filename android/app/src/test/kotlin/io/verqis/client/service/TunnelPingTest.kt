package io.verqis.client.service

import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

private const val EMPTY = "HTTP/1.1 204 No Content\r\n\r\n"

/** Gives every request [answers], each a write of its own, over connections it keeps open. [proxy] first takes a CONNECT. */
private class PageServer(private val proxy: Boolean = false, private val answers: List<String> = listOf(EMPTY)) : AutoCloseable {
    val server = ServerSocket(0)
    val connections = AtomicInteger()
    val requests = CopyOnWriteArrayList<String>()

    init {
        thread(isDaemon = true) {
            while (!server.isClosed) {
                val socket = try {
                    server.accept()
                } catch (e: java.io.IOException) {
                    return@thread
                }
                connections.incrementAndGet()
                thread(isDaemon = true) { serve(socket) }
            }
        }
    }

    private fun serve(socket: Socket): Unit = socket.use {
        val input = it.getInputStream().bufferedReader(Charsets.US_ASCII)
        val output = it.getOutputStream()
        var tunnelled = !proxy
        while (true) {
            val head = generateSequence { input.readLine() }.takeWhile { line -> line.isNotEmpty() }.toList()
            if (head.isEmpty()) return
            requests += head.joinToString("\n")
            val parts = if (tunnelled) answers else listOf("HTTP/1.1 200 Connection established\r\n\r\n")
            tunnelled = true
            for (part in parts) {
                output.write(part.toByteArray(Charsets.US_ASCII))
                output.flush()
            }
        }
    }

    override fun close() = server.close()
}

@RunWith(RobolectricTestRunner::class)
internal class TunnelPingTest {
    private val closing = mutableListOf<AutoCloseable>()

    @After
    fun closeAll() = closing.forEach(AutoCloseable::close)

    private fun <T : AutoCloseable> T.closed(): T = also { closing += it }

    @Test
    fun `a fresh connection is warmed by one unreported request and then kept`() {
        val page = PageServer().closed()
        val ping = TunnelPing(PingRoute.Tunnel, host = "127.0.0.1", port = page.server.localPort).closed()

        assertNotNull(ping.sample())
        assertNotNull(ping.sample())

        assertEquals(1, page.connections.get())
        assertEquals(3, page.requests.size)
        assertEquals("GET /generate_204 HTTP/1.1", page.requests.first().lines().first())
    }

    @Test
    fun `a proxy session is asked through its port with its login`() {
        val proxy = PageServer(proxy = true).closed()
        val ping = TunnelPing(PingRoute.Proxy(proxy.server.localPort, "u", "p")).closed()

        assertNotNull(ping.sample())

        val connect = proxy.requests.first().lines()
        assertEquals("CONNECT $PING_HOST:$PING_PORT HTTP/1.1", connect.first())
        assertEquals("Proxy-Authorization: Basic dTpw", connect.single { it.startsWith("Proxy-Authorization") })
    }

    @Test
    fun `an answer cut into pieces, its body with the end of its head, leaves the connection good for the next`() {
        val page = PageServer(answers = listOf("HTTP/1.1 2", "00 OK\r\nContent-Le", "ngth: 5\r\n\r\nhel", "lo")).closed()
        val ping = TunnelPing(PingRoute.Tunnel, host = "127.0.0.1", port = page.server.localPort).closed()

        repeat(2) { assertNotNull(ping.sample()) }

        assertEquals(1, page.connections.get())
        assertEquals(3, page.requests.size)
    }

    @Test
    fun `an answer whose body has no known end is timed and its connection let go`() {
        val page = PageServer(answers = listOf("HTTP/1.1 200 OK\r\n\r\nhello")).closed()
        val ping = TunnelPing(PingRoute.Tunnel, host = "127.0.0.1", port = page.server.localPort).closed()

        ping.sample()
        ping.sample()

        assertEquals(page.requests.size, page.connections.get())
    }

    @Test
    fun `a close ends a request still waiting for its answer`() {
        val page = PageServer(answers = emptyList()).closed()
        val ping = TunnelPing(PingRoute.Tunnel, host = "127.0.0.1", port = page.server.localPort).closed()
        val answers = CopyOnWriteArrayList<Long?>()
        val asking = thread(isDaemon = true) { answers += ping.sample() }
        waitUntil("the request reaching the page") { page.requests.isNotEmpty() }

        ping.close()
        asking.join(3_000)
        assertFalse("the close left the request waiting", asking.isAlive)

        assertEquals(listOf<Long?>(null), answers)
        assertEquals(1, page.connections.get())
    }

    @Test
    fun `nothing listening is silence, and so is a closed ping`() {
        val port = ServerSocket(0).use { it.localPort }

        assertNull(TunnelPing(PingRoute.Tunnel, host = "127.0.0.1", port = port).closed().sample())

        val page = PageServer().closed()
        val closed = TunnelPing(PingRoute.Tunnel, host = "127.0.0.1", port = page.server.localPort).apply { close() }
        assertNull(closed.sample())
    }
}
