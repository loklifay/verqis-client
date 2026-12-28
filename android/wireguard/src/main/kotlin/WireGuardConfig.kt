package io.verqis.client.wireguard

import io.verqis.client.protocol.BadConfigException
import io.verqis.client.protocol.InterfaceSpec
import io.verqis.client.protocol.appsFrom
import io.verqis.client.protocol.commaSeparatedSubnets
import io.verqis.client.protocol.followedNetworksFrom
import io.verqis.client.protocol.resolversFrom
import io.verqis.client.protocol.sitesFrom
import io.verqis.client.protocol.strings
import io.verqis.client.protocol.subnetEntries
import io.verqis.client.util.AddressFamily
import io.verqis.client.util.AddressRange
import io.verqis.client.util.Endpoint
import io.verqis.client.util.Subnet
import java.net.InetAddress
import java.net.UnknownHostException
import org.json.JSONObject

/** UDP over the endpoint's family, the transport header and the Poly1305 tag. */
private const val IPV4_HEADER = 20
private const val IPV6_HEADER = 40
private const val UDP_HEADER = 8
private const val TRANSPORT_HEADER = 16
private const val POLY1305_TAG = 16

private val ALL_IPV4 = Subnet.parse("0.0.0.0/0")
private val ALL_IPV6 = Subnet.parse("::/0")

/** A session of the WireGuard family: which server data it reads, and whether AmneziaWG is forced on. */
enum class WireGuardFamily(val protocol: String, internal val alwaysObfuscated: Boolean) {
    WIREGUARD("wireguard", alwaysObfuscated = false),
    AWG("awg", alwaysObfuscated = true);

    val dataKey: String get() = "${protocol}_config_data"

    companion object {
        /** Null for any other protocol. The name has no case. */
        fun of(protocol: String): WireGuardFamily? = entries.firstOrNull { it.protocol.equals(protocol.trim(), ignoreCase = true) }
    }
}

/** A WireGuard or AmneziaWG server as a session reads it: the interface, the peer and the router's text. */
class WireGuardConfig internal constructor(
    val spec: InterfaceSpec,
    val endpoint: Endpoint,
    /** The UAPI text: a `key=value` line each, every line ended, with no `set=1` before it. */
    val uapi: String,
    /** The server's own routes split the traffic, so the session's site lists were not applied. */
    val serverSplits: Boolean,
) {
    /** `address/prefix`, comma-separated, as the router takes interface addresses. */
    val addressList: String get() = spec.addresses.joinToString(",")

    companion object {
        /**
         * The session's own server from `<protocol>_config_data`, then the session's resolvers, sites,
         * followed networks and apps in that order. [resolve] finds the server's address and throws
         * [UnknownHostException] where it cannot.
         */
        fun ofSession(
            config: JSONObject,
            family: WireGuardFamily,
            ownPackage: String,
            resolve: (String) -> InetAddress,
        ): WireGuardConfig {
            val server = ServerData.read(config.getJSONObject(family.dataKey), family, resolve)
            val spec = server.specBuilder()
                .resolversFrom(config)
                .sitesFrom(config, server.splits)
                .followedNetworksFrom(config, server.splits)
                .appsFrom(config, ownPackage)
                .build()
            return server.configWith(spec)
        }

        /** The first hop of [entry]: its server alone, with none of the session's lists or resolvers. */
        fun ofFirstHop(entry: ClientEntry.WireGuard, resolve: (String) -> InetAddress): WireGuardConfig {
            val server = ServerData.read(entry.data, entry.family, resolve)
            return server.configWith(server.specBuilder().build())
        }
    }
}

private class ServerData(
    val addresses: List<Subnet>,
    val allowed: List<Subnet>,
    val mtu: Int,
    val endpoint: Endpoint,
    val keys: Keys,
    val extension: Extension?,
) {
    /** Anything but the two defaults means the server divides the traffic itself. */
    val splits: Boolean get() = allowed.any { it != ALL_IPV4 && it != ALL_IPV6 }

    /**
     * The server's own address goes into the tunnel where a third-party generator cut it out of the
     * routes. Routes of a VPN are readable by any app, and no loop exists with every engine socket protected.
     */
    val routes: List<Subnet> = run {
        val server = Subnet.of(endpoint.address)
        val sameFamily = allowed.filter { it.family == server.family }
        val serverRange = AddressRange.of(server)
        val covered = sameFamily.any { AddressRange.of(it).contains(serverRange) }
        if (sameFamily.isEmpty() || covered) allowed else allowed + server
    }

    fun specBuilder(): InterfaceSpec.Builder = InterfaceSpec.Builder(blocking = true, mtu = mtu).apply {
        addresses.forEach(::addAddress)
        routes.forEach(::includeRoute)
        allowBothFamilies = ALL_IPV4 in routes && routes.none { it.family == AddressFamily.IPV6 && it.prefix == 0 }
        packetCost = when (endpoint.address.let(AddressFamily::of)) {
            AddressFamily.IPV4 -> IPV4_HEADER
            AddressFamily.IPV6 -> IPV6_HEADER
        } + UDP_HEADER + TRANSPORT_HEADER + POLY1305_TAG + (extension?.s4 ?: 0)
    }

    fun configWith(spec: InterfaceSpec) = WireGuardConfig(spec, endpoint, uapi(), splits)

    private fun uapi(): String = buildString {
        fun line(key: String, value: Any) = append(key).append('=').append(value).append('\n')
        line("private_key", keys.private)
        extension?.writeTo(::line)
        extension?.optional?.forEach { (key, value) -> line(key, value) }
        line("replace_peers", "true")
        line("public_key", keys.public)
        routes.forEach { line("allowed_ip", it) }
        line("endpoint", endpoint)
        keys.keepalive?.takeIf { it != "0" }?.let { line("persistent_keepalive_interval", it) }
        keys.preshared?.let { line("preshared_key", it) }
    }

    companion object {
        fun read(data: JSONObject, family: WireGuardFamily, resolve: (String) -> InetAddress): ServerData {
            val addresses = commaSeparatedSubnets("client_ip", data.getString("client_ip"))
            val allowed = subnetEntries("allowed_ips", data.getJSONArray("allowed_ips").strings("allowed_ips")).distinct()
            val mtu = data.optionalInt("mtu") ?: 0
            val port = data.requiredInt("port")
            val keys = Keys.read(data)
            val obfuscated = family.alwaysObfuscated || data.optBoolean("isObfuscationEnabled")
            val extension = if (obfuscated) Extension.read(data) else null
            val address = resolve(data.getString("hostName").trim())
            return ServerData(addresses, allowed, mtu, Endpoint(address, port), keys, extension)
        }
    }
}

private class Keys(val private: String, val public: String, val preshared: String?, val keepalive: String?) {
    companion object {
        fun read(data: JSONObject) = Keys(
            private = base64AsHex("client_priv_key", data.getString("client_priv_key")),
            public = base64AsHex("server_pub_key", data.getString("server_pub_key")),
            preshared = data.optString("psk_key").takeIf { it.isNotBlank() }?.let { base64AsHex("psk_key", it) },
            keepalive = data.optString("persistent_keep_alive").takeIf { it.isNotEmpty() },
        )
    }
}

/** What AmneziaWG adds, as the router's UAPI names it. */
private class Extension(
    val jc: Int?,
    val jmin: Int?,
    val jmax: Int?,
    val s1: Int?,
    val s2: Int?,
    val s3: Int?,
    val s4: Int?,
    val headers: List<String?>,
    val signatures: List<String?>,
    /** Written whenever set, in this order. */
    val optional: List<Pair<String, String>>,
) {
    fun writeTo(line: (String, Any) -> Unit) {
        line("jc", required("Jc", jc))
        line("jmin", required("Jmin", jmin))
        line("jmax", required("Jmax", jmax))
        line("s1", required("S1", s1))
        line("s2", required("S2", s2))
        s3?.let { line("s3", it) }
        s4?.let { line("s4", it) }
        headers.forEachIndexed { index, header -> line("h${index + 1}", required("H${index + 1}", header)) }
        signatures.forEachIndexed { index, signature -> signature?.let { line("i${index + 1}", it) } }
    }

    private fun <T : Any> required(field: String, value: T?): T =
        value ?: throw BadConfigException("The AmneziaWG parameter $field is missing")

    companion object {
        private val TRUE_WORDS = setOf("on", "1", "true", "t", "yes")

        private val TEXTS = listOf(
            "ContentPaddingAddition" to "content_padding_addition",
            "RekeyAfterTime" to "rekey_after_time",
            "RekeyTimeout" to "rekey_timeout",
            "RejectAfterTime" to "reject_after_time",
            "KeepaliveTimeout" to "keepalive_timeout",
            "MaxHandshakeAttempts" to "max_handshake_attempts",
        )

        private val FLAGS = listOf("RandomTrailers" to "random_trailers", "DisableCookies" to "disable_cookies")

        fun read(data: JSONObject): Extension {
            fun trimmed(name: String) = data.optString(name).trim().takeIf { it.isNotEmpty() }
            val optional = buildList {
                trimmed("HeaderProtectionKey")?.let { add("header_protection_key" to base64AsHex("HeaderProtectionKey", it)) }
                TEXTS.forEach { (name, key) -> trimmed(name)?.let { add(key to it) } }
                FLAGS.forEach { (name, key) ->
                    trimmed(name)?.let { add(key to if (it.lowercase() in TRUE_WORDS) "1" else "0") }
                }
            }
            return Extension(
                jc = data.optionalInt("Jc"),
                jmin = data.optionalInt("Jmin"),
                jmax = data.optionalInt("Jmax"),
                s1 = data.optionalInt("S1"),
                s2 = data.optionalInt("S2"),
                s3 = data.optionalInt("S3"),
                s4 = data.optionalInt("S4"),
                headers = (1..4).map { trimmed("H$it") },
                signatures = (1..5).map { index -> data.optString("I$index").takeIf { it.isNotEmpty() } },
                optional = optional,
            )
        }
    }
}
