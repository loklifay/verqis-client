package io.verqis.client.util

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class AddressRangeTest {

    private fun range(text: String) = AddressRange.of(Subnet.parse(text))

    private fun between(first: String, last: String) = AddressRange.between(parseAddress(first), parseAddress(last))

    private fun texts(subnets: List<Subnet>) = subnets.map { it.toString() }

    private fun set(vararg ranges: String) = AddressSet().apply { ranges.forEach { add(range(it)) } }

    private fun include(text: String) = RouteStep(Subnet.parse(text), include = true)

    private fun exclude(text: String) = RouteStep(Subnet.parse(text), include = false)

    @Test
    fun `host bits are dropped when a range is built from a subnet`() {
        val built = range("10.0.0.5/8")

        assertEquals("10.0.0.0", built.first.canonicalText())
        assertEquals("10.255.255.255", built.last.canonicalText())
    }

    @Test
    fun `length zero is the whole family`() {
        val all = range("0.0.0.0/0")

        assertEquals("0.0.0.0", all.first.canonicalText())
        assertEquals("255.255.255.255", all.last.canonicalText())
    }

    @Test
    fun `a range holds what lies inside it`() {
        assertTrue(range("203.0.113.0/24").contains(range("203.0.113.10/32")))
        assertFalse(range("198.51.100.0/24").contains(range("203.0.113.10/32")))
    }

    @Test
    fun `overlapping and adjacent ranges merge`() {
        assertEquals(range("10.0.0.0/23"), range("10.0.0.0/24").mergeWith(range("10.0.1.0/24")))
        assertEquals(between("10.0.0.0", "10.0.1.255"), range("10.0.0.0/24").mergeWith(between("10.0.0.128", "10.0.1.255")))
    }

    @Test
    fun `apart ranges and two families do not merge`() {
        assertNull(range("10.0.0.0/24").mergeWith(range("10.0.2.0/24")))
        assertNull(range("255.255.255.255/32").mergeWith(range("::/128")))
    }

    @Test
    fun `subtraction leaves nothing one or two remainders or says no overlap`() {
        assertEquals(emptyList<AddressRange>(), range("10.0.0.0/24").subtract(range("10.0.0.0/16")))
        assertNull(range("10.0.0.0/24").subtract(range("10.1.0.0/24")))
        assertEquals(
            listOf(between("10.0.0.0", "10.0.0.127")),
            range("10.0.0.0/24").subtract(between("10.0.0.128", "10.0.0.255"))
        )
        assertEquals(
            listOf(between("10.0.0.0", "10.0.0.9"), between("10.0.0.21", "10.0.0.255")),
            range("10.0.0.0/24").subtract(between("10.0.0.10", "10.0.0.20"))
        )
    }

    @Test
    fun `a range decomposes into aligned subnets`() {
        assertEquals(
            listOf("10.0.0.1/32", "10.0.0.2/31", "10.0.0.4/31", "10.0.0.6/32"),
            texts(between("10.0.0.1", "10.0.0.6").toSubnets())
        )
    }

    @Test
    fun `order is by family then start then end`() {
        val sorted = listOf(range("::/128"), range("10.0.0.0/8"), range("10.0.0.0/24"), range("9.0.0.0/8")).sorted()

        assertEquals(listOf(range("9.0.0.0/8"), range("10.0.0.0/24"), range("10.0.0.0/8"), range("::/128")), sorted)
    }

    @Test
    fun `adjacent additions join`() {
        assertEquals(listOf("10.0.0.0/23"), texts(set("10.0.0.0/24", "10.0.1.0/24").toSubnets()))
    }

    @Test
    fun `a range already covered changes nothing`() {
        assertEquals(listOf("10.0.0.0/16"), texts(set("10.0.0.0/16", "10.0.5.0/24").toSubnets()))
    }

    @Test
    fun `an addition joins everything it touches`() {
        val merged = set("10.0.0.0/24", "10.0.2.0/24", "10.0.4.0/24").apply { add(between("10.0.0.0", "10.0.4.255")) }

        assertEquals(listOf(between("10.0.0.0", "10.0.4.255").toSubnets()).flatten(), merged.toSubnets())
    }

    @Test
    fun `removal replaces what it touches with the remainders`() {
        val cut = set("10.0.0.0/16").apply { remove(range("10.0.1.0/24")) }

        assertEquals(
            listOf("10.0.0.0/24", "10.0.2.0/23", "10.0.4.0/22", "10.0.8.0/21", "10.0.16.0/20", "10.0.32.0/19", "10.0.64.0/18", "10.0.128.0/17"),
            texts(cut.toSubnets())
        )
    }

    @Test
    fun `removal in one family leaves the other alone`() {
        val cut = set("10.0.0.0/8", "2000::/3").apply { remove(range("2001::/16")) }

        assertTrue(cut.toSubnets().contains(Subnet.parse("10.0.0.0/8")))
        assertFalse(cut.toSubnets().contains(Subnet.parse("2001::/16")))
    }

    @Test
    fun `excluding a private block from everything`() {
        val result = coveringSubnets(listOf(include("0.0.0.0/0"), exclude("10.0.0.0/8")))

        assertEquals(
            listOf(
                "0.0.0.0/5", "8.0.0.0/7", "11.0.0.0/8", "12.0.0.0/6", "16.0.0.0/4", "32.0.0.0/3",
                "64.0.0.0/3", "96.0.0.0/4", "112.0.0.0/5", "120.0.0.0/6", "124.0.0.0/7", "126.0.0.0/8", "128.0.0.0/1"
            ),
            texts(result)
        )
    }

    @Test
    fun `both families together`() {
        val result = texts(coveringSubnets(listOf(include("0.0.0.0/0"), include("2000::/3"), exclude("2001:db8::/32"))))

        val v4 = listOf(
            "0.0.0.0/2", "64.0.0.0/3", "96.0.0.0/4", "112.0.0.0/5", "120.0.0.0/6", "124.0.0.0/7", "126.0.0.0/8", "128.0.0.0/1"
        )
        val v6 = result.drop(v4.size)
        assertEquals(v4, result.take(v4.size))
        assertEquals(29, v6.size)
        assertEquals("2000::/16", v6.first())
        assertEquals("2001::/21", v6[1])
        assertTrue(v6.contains("2001:db0::/29"))
        assertTrue(v6.contains("2001:db9::/32"))
        assertEquals("3000::/4", v6.last())
        assertFalse(v6.contains("2001:db8::/32"))
    }

    @Test
    fun `operation order matters`() {
        val result = coveringSubnets(listOf(include("10.0.0.0/8"), exclude("10.1.0.0/16"), include("10.1.2.0/24")))

        val covered = AddressSet().apply { result.forEach { add(AddressRange.of(it)) } }
        assertTrue(covered.toSubnets().any { AddressRange.of(it).contains(range("10.1.2.0/24")) })
    }

    @Test
    fun `the edges of the address space do not overflow`() {
        assertEquals(listOf("255.255.255.0/24"), texts(range("255.255.255.0/24").toSubnets()))
        assertEquals(listOf("0.0.0.0/24"), texts(range("0.0.0.0/24").toSubnets()))
        assertEquals(listOf("::/128"), texts(range("::/128").toSubnets()))
        val top = "ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff"
        assertEquals(listOf("$top/128"), texts(range("$top/128").toSubnets()))
        assertEquals(listOf<AddressRange>(), range("$top/128").subtract(range("$top/128")))
        val separate = set("255.255.255.255/32", "::/128")
        assertEquals(listOf("255.255.255.255/32", "::/128"), texts(separate.toSubnets()))
    }

    @Test
    fun `an ipv6 range keeps its mapped-looking subnets as ipv6`() {
        val cut = set("::/0").apply { remove(range("0:0:0:0:0:ffff:0:0/96")) }

        assertTrue(cut.toSubnets().all { it.family == AddressFamily.IPV6 })
    }

    @Test
    fun `a backwards range and a range across families are argument errors`() {
        assertThrows(IllegalArgumentException::class.java) { between("10.0.0.9", "10.0.0.1") }
        assertThrows(IllegalArgumentException::class.java) { between("10.0.0.1", "::1") }
    }
}
