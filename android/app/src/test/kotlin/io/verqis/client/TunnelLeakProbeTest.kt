package io.verqis.client

import android.os.SystemClock
import java.io.ByteArrayInputStream
import java.io.InputStream
import java.net.InetAddress
import java.time.Duration
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.shadows.ShadowSystemClock

@RunWith(RobolectricTestRunner::class)
internal class TunnelLeakProbeTest {

    private fun response(status: String, body: String) = "HTTP/1.1 $status\r\nContent-Type: text/plain\r\n\r\n$body".toByteArray()

    @Test
    fun `the address is the body of a successful answer`() {
        assertEquals("203.0.113.7", exitAddressOf(response("200 OK", "203.0.113.7\n")))
        assertEquals("2001:db8::7", exitAddressOf(response("200 OK", "2001:db8::7")))
    }

    @Test
    fun `an answer that is not a success or not an address names nothing`() {
        assertNull(exitAddressOf(response("404 Not Found", "203.0.113.7")))
        assertNull(exitAddressOf(response("200 OK", "<html>blocked</html>")))
        assertNull(exitAddressOf(response("200 OK", "999.0.113.7")))
        assertNull(exitAddressOf(response("200 OK", "example.com")))
        assertNull(exitAddressOf("203.0.113.7".toByteArray()))
    }

    @Test
    fun `a whole answer within the limit is read`() {
        val answer = response("200 OK", "203.0.113.7")

        val read = readResponse(ByteArrayInputStream(answer), SystemClock.elapsedRealtime() + 5_000) {}

        assertArrayEquals(answer, read)
    }

    @Test
    fun `an answer past the limit is dropped before it is all held`() {
        var served = 0
        val endless = object : InputStream() {
            override fun read(): Int = 'a'.code

            override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
                served += length
                buffer.fill('a'.code.toByte(), offset, offset + length)
                return length
            }
        }

        assertNull(readResponse(endless, SystemClock.elapsedRealtime() + 5_000) {})
        assertTrue(served <= LEAK_RESPONSE_LIMIT + 1)
    }

    @Test
    fun `an answer dripping a byte at a time ends at the deadline`() {
        val timeouts = mutableListOf<Int>()
        val dripping = object : InputStream() {
            override fun read(): Int = 'a'.code

            override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
                ShadowSystemClock.advanceBy(Duration.ofSeconds(1))
                buffer[offset] = 'a'.code.toByte()
                return 1
            }
        }

        assertNull(readResponse(dripping, SystemClock.elapsedRealtime() + 5_000) { timeouts += it })
        assertEquals(listOf(5_000, 4_000, 3_000, 2_000, 1_000), timeouts)
    }

    @Test
    fun `a lookup that hangs is given up at the deadline`() {
        val started = System.nanoTime()

        val found = TunnelLeakProbe.lookUp("api.ipify.org", SystemClock.elapsedRealtime() + 200) {
            Thread.sleep(10_000)
            InetAddress.getLoopbackAddress()
        }

        assertNull(found)
        assertTrue(Duration.ofNanos(System.nanoTime() - started) < Duration.ofSeconds(5))
    }
}
