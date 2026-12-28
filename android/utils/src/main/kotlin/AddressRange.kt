package io.verqis.client.util

import java.math.BigInteger
import java.net.Inet6Address
import java.net.InetAddress
import java.util.TreeSet

/** A continuous run of addresses of one family, ordered IPv4 first, then by start, then by end. */
class AddressRange private constructor(
    val family: AddressFamily,
    private val start: BigInteger,
    private val end: BigInteger
) : Comparable<AddressRange> {

    val first: InetAddress get() = address(family, start)
    val last: InetAddress get() = address(family, end)

    /** Begins no later than [other] ends, both of one family. */
    internal fun startsByEndOf(other: AddressRange): Boolean = start <= other.end

    fun contains(other: AddressRange): Boolean =
        family == other.family && start <= other.start && other.end <= end

    /** Null unless the two overlap or touch. */
    fun mergeWith(other: AddressRange): AddressRange? {
        if (family != other.family) return null
        val (low, high) = if (this <= other) this to other else other to this
        if (high.start > low.end + BigInteger.ONE) return null
        return AddressRange(family, low.start, low.end.max(high.end))
    }

    /** Null when the two do not intersect, empty when [other] covers this, else what is left of this. */
    fun subtract(other: AddressRange): List<AddressRange>? {
        if (family != other.family || other.start > end || other.end < start) return null
        return buildList {
            if (start < other.start) add(AddressRange(family, start, other.start - BigInteger.ONE))
            if (other.end < end) add(AddressRange(family, other.end + BigInteger.ONE, end))
        }
    }

    /** The smallest ascending list of subnets aligned to their own length. */
    fun toSubnets(): List<Subnet> = buildList {
        var cursor = start
        while (cursor <= end) {
            val alignment = if (cursor.signum() == 0) family.bits else cursor.lowestSetBit
            val remaining = (end - cursor + BigInteger.ONE).bitLength() - 1
            val hostBits = minOf(alignment, remaining)
            add(Subnet(address(family, cursor), family.bits - hostBits))
            cursor += BigInteger.ONE.shiftLeft(hostBits)
        }
    }

    override fun compareTo(other: AddressRange): Int =
        compareValuesBy(this, other, { it.family }, { it.start }, { it.end })

    override fun equals(other: Any?): Boolean =
        other is AddressRange && family == other.family && start == other.start && end == other.end

    override fun hashCode(): Int = 31 * (31 * family.hashCode() + start.hashCode()) + end.hashCode()

    override fun toString(): String = "${first.canonicalText()}-${last.canonicalText()}"

    companion object {
        fun between(first: InetAddress, last: InetAddress): AddressRange {
            val family = AddressFamily.of(first)
            require(family == AddressFamily.of(last)) { "A range cannot span two address families" }
            val start = BigInteger(1, first.address)
            val end = BigInteger(1, last.address)
            require(start <= end) { "A range cannot start after it ends" }
            return AddressRange(family, start, end)
        }

        fun of(subnet: Subnet): AddressRange {
            val family = subnet.family
            val hostBits = family.bits - subnet.prefix
            val start = BigInteger(1, subnet.address.address).shiftRight(hostBits).shiftLeft(hostBits)
            return AddressRange(family, start, start + BigInteger.ONE.shiftLeft(hostBits) - BigInteger.ONE)
        }

        fun of(address: InetAddress, prefix: Int): AddressRange = of(Subnet.of(address, prefix))

        fun of(text: String, prefix: Int): AddressRange = of(Subnet.of(text, prefix))

        /** Inet6Address directly: the general factory would turn a mapped IPv6 value into IPv4. */
        private fun address(family: AddressFamily, value: BigInteger): InetAddress {
            val bytes = ByteArray(family.bytes)
            val raw = value.toByteArray()
            val length = minOf(raw.size, bytes.size)
            System.arraycopy(raw, raw.size - length, bytes, bytes.size - length, length)
            return if (family == AddressFamily.IPV4) {
                InetAddress.getByAddress(bytes)
            } else {
                Inet6Address.getByAddress(null, bytes, -1)
            }
        }
    }
}

/** Ordered ranges of both families, never overlapping or touching. */
class AddressSet {
    private val ranges = TreeSet<AddressRange>()

    fun add(range: AddressRange) {
        var merged = range
        ranges.floor(merged)?.let { lower ->
            lower.mergeWith(merged)?.let {
                ranges.remove(lower)
                merged = it
            }
        }
        while (true) {
            val next = ranges.ceiling(merged) ?: break
            merged = next.mergeWith(merged)?.also { ranges.remove(next) } ?: break
        }
        ranges.add(merged)
    }

    fun remove(range: AddressRange) {
        val from = ranges.floor(range)?.takeIf { it.family == range.family } ?: range
        val touched = ranges.tailSet(from, true)
            .takeWhile { it.family == range.family && it.startsByEndOf(range) }
        for (item in touched) {
            val left = item.subtract(range) ?: continue
            ranges.remove(item)
            ranges.addAll(left)
        }
    }

    fun toSubnets(): List<Subnet> = ranges.flatMap { it.toSubnets() }
}

data class RouteStep(val subnet: Subnet, val include: Boolean)

/**
 * What to route where the system cannot exclude a route (before API 33): the steps applied in
 * order, then loopback removed in both families.
 */
fun coveringSubnets(steps: List<RouteStep>): List<Subnet> {
    val set = AddressSet()
    for (step in steps) {
        val range = AddressRange.of(step.subnet)
        if (step.include) set.add(range) else set.remove(range)
    }
    set.remove(AddressRange.of("127.0.0.0", 8))
    set.remove(AddressRange.of("::1", 128))
    return set.toSubnets()
}
