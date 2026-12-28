package io.verqis.client.util

import java.net.Inet4Address
import java.net.Inet6Address
import java.net.InetAddress
import java.net.UnknownHostException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class AddressesTest {

    private fun address(text: String): InetAddress = parseAddress(text)

    private fun canonical(text: String): String = address(text).canonicalText()

    @Test
    fun `an ipv4 literal parses to its octets`() {
        val parsed = address("192.168.1.23")

        assertTrue(parsed is Inet4Address)
        assertEquals("192.168.1.23", parsed.canonicalText())
    }

    @Test
    fun `an ipv6 literal parses plain and in brackets`() {
        assertTrue(address("2001:db8::7") is Inet6Address)
        assertEquals(address("2001:db8::7"), address("[2001:db8::7]"))
    }

    @Test
    fun `a mapped literal becomes ipv4`() {
        val parsed = address("::ffff:203.0.113.7")

        assertTrue(parsed is Inet4Address)
        assertEquals("203.0.113.7", parsed.canonicalText())
    }

    @Test
    fun `an embedded ipv4 tail is read as two groups`() {
        assertEquals("64:ff9b::cb00:7107", canonical("64:ff9b::203.0.113.7"))
    }

    @Test
    fun `host names empty text and garbage are parse errors and never reach dns`() {
        listOf(
            "",
            "example.org",
            "localhost",
            "not an address",
            "1.2.3",
            "1.2.3.4.5",
            "256.0.0.1",
            "010.0.0.1",
            "1.2.3.",
            "1.2.3.+4",
            "1.2.3.\u0664",
            "[1.2.3.4]",
            "[]",
            "1::2::3",
            ":1:2:3:4:5:6:7",
            "1:2:3:4:5:6:7",
            "1:2:3:4:5:6:7:8:9",
            "12345::",
            "::g",
            "1:2:3:4:5:6:7::8"
        ).forEach { text ->
            assertThrows(text, UnknownHostException::class.java) { parseAddress(text) }
        }
    }

    @Test
    fun `canonical text follows rfc 5952`() {
        assertEquals("2001:db8::7", canonical("2001:db8:0:0:0:0:0:7"))
        assertEquals("::1", canonical("0:0:0:0:0:0:0:1"))
        assertEquals("::", canonical("0:0:0:0:0:0:0:0"))
        assertEquals("1::", canonical("1:0:0:0:0:0:0:0"))
        assertEquals("1::2:0:0:3:4", canonical("1:0:0:2:0:0:3:4"))
        assertEquals("1:0:2:3:4:5:6:7", canonical("1:0:2:3:4:5:6:7"))
    }

    @Test
    fun `a zone is kept in the canonical text`() {
        assertEquals("fe80::1%5", canonical("fe80::1%5"))
    }

    @Test
    fun `the text forms of a subnet`() {
        val v4 = Subnet.parse("192.168.1.23/24")
        val v6 = Subnet.parse("fd00::5")

        assertEquals(AddressFamily.IPV4, v4.family)
        assertEquals(24, v4.prefix)
        assertEquals("192.168.1.23/24", v4.toString())
        assertEquals(AddressFamily.IPV6, v6.family)
        assertEquals(128, v6.prefix)
        assertEquals("fd00::5/128", v6.toString())
    }

    @Test
    fun `a subnet built from text is canonical`() {
        assertEquals("2001:db8::1/64", Subnet.of("2001:0db8:0000:0000:0000:0000:0000:0001", 64).toString())
    }

    @Test
    fun `equality looks at address and length`() {
        assertNotEquals(Subnet.parse("10.0.0.5/8"), Subnet.parse("10.0.0.0/8"))
        assertEquals(Subnet.parse("2000::0/3"), Subnet.parse("2000::/3"))
        assertEquals(1, setOf(Subnet.parse("2000::0/3"), Subnet.parse("2000::/3")).size)
    }

    @Test
    fun `a single address is a full-length subnet`() {
        assertEquals(32, Subnet.of(address("10.0.0.1")).prefix)
        assertEquals(128, Subnet.of(address("::1")).prefix)
    }

    @Test
    fun `a length that is not a number is a number format error`() {
        assertThrows(NumberFormatException::class.java) { Subnet.parse("10.0.0.0/x") }
    }

    @Test
    fun `a length outside the family's range is an argument error`() {
        assertThrows(IllegalArgumentException::class.java) { Subnet.of("10.0.0.0", 33) }
        assertThrows(IllegalArgumentException::class.java) { Subnet.of("10.0.0.0", -1) }
        assertThrows(IllegalArgumentException::class.java) { Subnet.of("::", 129) }
        assertThrows(IllegalArgumentException::class.java) { Subnet.parse("::/-1") }
    }

    @Test
    fun `a mapped literal sheds 96 from its length`() {
        val subnet = Subnet.of("::ffff:10.0.0.1", 120)

        assertEquals("10.0.0.1/24", subnet.toString())
        assertEquals("10.0.0.1/32", Subnet.parse("::ffff:10.0.0.1").toString())
        assertThrows(IllegalArgumentException::class.java) { Subnet.of("::ffff:10.0.0.1", 95) }
    }

    @Test
    fun `an endpoint prints per family and compares by both parts`() {
        val v4 = Endpoint(address("203.0.113.10"), 51820)
        val v6 = Endpoint(address("2001:db8::1"), 443)

        assertEquals("203.0.113.10:51820", v4.toString())
        assertEquals("[2001:db8::1]:443", v6.toString())
        assertEquals(v4, Endpoint(address("203.0.113.10"), 51820))
        assertNotEquals(v4, Endpoint(address("203.0.113.10"), 443))
    }

    @Test
    fun `a link-local address is dialled by the number of its zone`() {
        val raw = byteArrayOf(0xfe.toByte(), 0x80.toByte()) + ByteArray(13) + byteArrayOf(1)

        assertEquals("fe80::1%3", Inet6Address.getByAddress(null, raw, 3).dialableText())
        assertEquals("2001:db8::1", address("2001:db8::1").dialableText())
        assertEquals("192.168.1.1", address("192.168.1.1").dialableText())
    }
}
