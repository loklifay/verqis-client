package io.verqis.client.util

import java.net.Inet4Address
import java.net.Inet6Address
import java.net.InetAddress
import java.net.NetworkInterface
import java.net.SocketException
import java.net.UnknownHostException

enum class AddressFamily(val bits: Int) {
    IPV4(32),
    IPV6(128);

    internal val bytes: Int get() = bits / 8

    companion object {
        fun of(address: InetAddress): AddressFamily = if (address is Inet4Address) IPV4 else IPV6
    }
}

private const val MAPPED_PREFIX_BITS = 96
private const val GROUPS = 8

private val MAPPED_PREFIX = ByteArray(10) + byteArrayOf(0xff.toByte(), 0xff.toByte())

internal class Literal(val address: InetAddress, val wasMapped: Boolean)

/**
 * An IPv4 or IPv6 literal, IPv6 optionally in brackets or with a zone. Never a host name: nothing
 * here reaches DNS, which a caller on the main thread could not afford.
 */
@Throws(UnknownHostException::class)
fun parseAddress(text: String): InetAddress = parseLiteral(text).address

internal fun parseLiteral(text: String): Literal {
    val bracketed = text.length >= 2 && text.first() == '[' && text.last() == ']'
    val bare = if (bracketed) text.substring(1, text.length - 1) else text
    if (!bracketed) parseIpv4(bare)?.let { return Literal(InetAddress.getByAddress(it), wasMapped = false) }
    return parseIpv6(bare) ?: throw UnknownHostException("Not an IP address literal")
}

private fun parseIpv4(text: String): ByteArray? {
    val parts = text.split('.')
    if (parts.size != 4) return null
    return ByteArray(4) { index ->
        val part = parts[index]
        val isDecimal = part.length in 1..3 && part.all { it in '0'..'9' }
        // A leading zero reads as octal to some parsers and decimal to others.
        if (!isDecimal || (part.length > 1 && part[0] == '0')) return null
        val value = part.toInt()
        if (value > 255) return null
        value.toByte()
    }
}

private fun parseIpv6(text: String): Literal? {
    val zoneAt = text.indexOf('%')
    val body = if (zoneAt >= 0) text.substring(0, zoneAt) else text
    val zone = if (zoneAt >= 0) text.substring(zoneAt + 1) else null
    val bytes = ipv6Bytes(body) ?: return null
    if (isMapped(bytes)) {
        return Literal(InetAddress.getByAddress(bytes.copyOfRange(12, 16)), wasMapped = true)
    }
    val address = if (zone == null) {
        Inet6Address.getByAddress(null, bytes, -1)
    } else {
        scoped(bytes, zone) ?: return null
    }
    return Literal(address, wasMapped = false)
}

private fun scoped(bytes: ByteArray, zone: String): InetAddress? {
    zone.toIntOrNull()?.takeIf { it >= 0 }?.let { return Inet6Address.getByAddress(null, bytes, it) }
    return try {
        NetworkInterface.getByName(zone)?.let { Inet6Address.getByAddress(null, bytes, it) }
    } catch (e: SocketException) {
        Log.w("Addresses", "The zone of an address could not be resolved: $e")
        null
    } catch (e: UnknownHostException) {
        Log.w("Addresses", "The zone of an address could not be resolved: $e")
        null
    }
}

private fun ipv6Bytes(text: String): ByteArray? {
    val expanded = withEmbeddedIpv4AsHex(text) ?: return null
    val sides = expanded.split("::")
    if (sides.size > 2) return null
    val head = groups(sides[0]) ?: return null
    val tail = if (sides.size == 2) groups(sides[1]) ?: return null else emptyList()
    val zeros = GROUPS - head.size - tail.size
    if (sides.size == 2 && zeros < 1) return null
    if (sides.size == 1 && zeros != 0) return null
    val all = head + List(zeros) { 0 } + tail
    return ByteArray(GROUPS * 2) { index ->
        val group = all[index / 2]
        (if (index % 2 == 0) group ushr 8 else group and 0xff).toByte()
    }
}

private fun withEmbeddedIpv4AsHex(text: String): String? {
    if ('.' !in text) return text
    val lastColon = text.lastIndexOf(':')
    if (lastColon < 0) return null
    val embedded = parseIpv4(text.substring(lastColon + 1)) ?: return null
    val high = (embedded[0].toInt() and 0xff shl 8) or (embedded[1].toInt() and 0xff)
    val low = (embedded[2].toInt() and 0xff shl 8) or (embedded[3].toInt() and 0xff)
    return text.substring(0, lastColon + 1) + high.toString(16) + ":" + low.toString(16)
}

private fun groups(text: String): List<Int>? {
    if (text.isEmpty()) return emptyList()
    return text.split(':').map { group ->
        if (group.length !in 1..4 || !group.all(Char::isHexDigitAscii)) return null
        group.toInt(16)
    }
}

private fun Char.isHexDigitAscii(): Boolean = this in '0'..'9' || this in 'a'..'f' || this in 'A'..'F'

internal fun isMapped(bytes: ByteArray): Boolean =
    bytes.size == 16 && bytes.copyOfRange(0, 12).contentEquals(MAPPED_PREFIX)

/** With the zone by number: the Go runtime cannot list interfaces in an app to find one by name. */
fun InetAddress.dialableText(): String {
    val zone = (this as? Inet6Address)?.scopeId ?: 0
    return canonicalText().substringBefore('%') + if (zone > 0) "%$zone" else ""
}

/** The form the engines' configs and every diagnostic share: RFC 5952 for IPv6, the zone kept. */
fun InetAddress.canonicalText(): String {
    val raw = address
    if (raw.size == 4) return raw.joinToString(".") { (it.toInt() and 0xff).toString() }
    val groups = (0 until GROUPS).map { ((raw[it * 2].toInt() and 0xff) shl 8) or (raw[it * 2 + 1].toInt() and 0xff) }
    val run = longestZeroRun(groups)
    val text = if (run == null) {
        groups.joinToString(":") { it.toString(16) }
    } else {
        val head = groups.subList(0, run.first).joinToString(":") { it.toString(16) }
        val tail = groups.subList(run.last + 1, GROUPS).joinToString(":") { it.toString(16) }
        "$head::$tail"
    }
    val zone = hostAddress?.substringAfter('%', "").orEmpty()
    return if (zone.isEmpty()) text else "$text%$zone"
}

/** The first of the longest runs, and only of two groups or more. */
private fun longestZeroRun(groups: List<Int>): IntRange? {
    var best: IntRange? = null
    var start = -1
    for (index in 0..groups.size) {
        if (index < groups.size && groups[index] == 0) {
            if (start < 0) start = index
            continue
        }
        if (start >= 0) {
            val found = start until index
            if (found.count() >= 2 && found.count() > (best?.count() ?: 0)) best = found
            start = -1
        }
    }
    return best
}

/** Address and prefix length. The host bits are kept: an interface's own address is a legal value. */
class Subnet internal constructor(val address: InetAddress, val prefix: Int) {

    val family: AddressFamily get() = AddressFamily.of(address)

    override fun equals(other: Any?): Boolean =
        other is Subnet && address == other.address && prefix == other.prefix

    override fun hashCode(): Int = 31 * address.hashCode() + prefix

    override fun toString(): String = "${address.canonicalText()}/$prefix"

    companion object {
        fun of(address: InetAddress, prefix: Int): Subnet {
            val raw = address.address
            if (address is Inet6Address && isMapped(raw)) {
                return mapped(InetAddress.getByAddress(raw.copyOfRange(12, 16)), prefix)
            }
            return checked(address, prefix)
        }

        fun of(address: InetAddress): Subnet = of(address, AddressFamily.of(address).bits)

        fun of(text: String, prefix: Int): Subnet {
            val literal = parseLiteral(text)
            return if (literal.wasMapped) mapped(literal.address, prefix) else checked(literal.address, prefix)
        }

        /** `address/length`, or `address` for a full-length prefix. */
        fun parse(text: String): Subnet {
            val slash = text.indexOf('/')
            return if (slash < 0) {
                of(parseLiteral(text).address)
            } else {
                of(text.substring(0, slash), text.substring(slash + 1).toInt())
            }
        }

        private fun mapped(address: InetAddress, prefix: Int): Subnet {
            require(prefix in MAPPED_PREFIX_BITS..AddressFamily.IPV6.bits) {
                "A prefix of an IPv4-mapped address is 96 to 128, got $prefix"
            }
            return checked(address, prefix - MAPPED_PREFIX_BITS)
        }

        private fun checked(address: InetAddress, prefix: Int): Subnet {
            val bits = AddressFamily.of(address).bits
            require(prefix in 0..bits) { "A prefix for this family is 0 to $bits, got $prefix" }
            return Subnet(address, prefix)
        }
    }
}

data class Endpoint(val address: InetAddress, val port: Int) {
    override fun toString(): String =
        if (AddressFamily.of(address) == AddressFamily.IPV4) {
            "${address.canonicalText()}:$port"
        } else {
            "[${address.canonicalText()}]:$port"
        }
}
