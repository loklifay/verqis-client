package io.verqis.client.service

import android.os.Bundle
import io.verqis.client.util.parseAddress
import java.net.Inet6Address
import java.net.UnknownHostException
import org.json.JSONObject

/**
 * The session's config as the window reads one it has, so a window that never saw it reads the same:
 * the rules must agree with `ipv6ModeOfRoutes` and `sessionResolverOf` on the Dart side.
 */
internal data class SessionReading(
    val container: String = "",
    val variant: String = "",
    val protocol: String = "",
    val ipv6: String = "",
    val resolverAddress: String = "",
    val resolverTransport: String = "",
    val systemDns: Boolean = false,
    val nameIsAddress: Boolean = false,
    val terms: String = "",
    val movedByNetwork: Boolean = false,
) {
    fun putInto(bundle: Bundle) {
        bundle.putString(ChannelKeys.SESSION_CONTAINER, container)
        bundle.putString(ChannelKeys.SESSION_VARIANT, variant)
        bundle.putString(ChannelKeys.SESSION_PROTOCOL, protocol)
        bundle.putString(ChannelKeys.SESSION_IPV6, ipv6)
        bundle.putString(ChannelKeys.SESSION_RESOLVER_ADDRESS, resolverAddress)
        bundle.putString(ChannelKeys.SESSION_RESOLVER_TRANSPORT, resolverTransport)
        bundle.putBoolean(ChannelKeys.SESSION_SYSTEM_DNS, systemDns)
        bundle.putBoolean(ChannelKeys.SESSION_NAME_IS_ADDRESS, nameIsAddress)
        bundle.putString(ChannelKeys.SESSION_TERMS, terms)
        bundle.putBoolean(ChannelKeys.SESSION_MOVED_BY_NETWORK, movedByNetwork)
    }

    companion object {
        val NONE = SessionReading()

        private val IPV6_MODES = setOf("block", "bypass", "tunnel")

        fun of(config: JSONObject): SessionReading {
            val protocol = config.optString("protocol")
            return SessionReading(
                container = config.optString("sessionContainer"),
                variant = config.optString("sessionVariant"),
                protocol = protocol,
                ipv6 = config.optString("ipv6Mode").takeIf { it in IPV6_MODES }
                    ?: config.optJSONObject("${protocol}_config_data")?.let(::ipv6ModeOfRoutes).orEmpty(),
                resolverAddress = config.optString("dns1"),
                resolverTransport = config.optString("dnsTransport"),
                systemDns = config.optBoolean("systemDns"),
                nameIsAddress = nameIsAddress(config, protocol),
                terms = config.optJSONObject("sessionTerms")?.toString().orEmpty(),
                movedByNetwork = config.optBoolean(NETWORK_MOVED_KEY),
            )
        }

        /** As the desktop service reads it: the protocol's host first, then the config's. A bare literal, never bracketed. */
        private fun nameIsAddress(config: JSONObject, protocol: String): Boolean {
            val description = config.optString("description")
            if (description.isEmpty()) return false
            val host = config.optJSONObject("${protocol}_config_data")?.optString("hostName").orEmpty()
                .ifEmpty { config.optString("hostName") }
            return description.equals(host, ignoreCase = true) || (!description.startsWith('[') && isLiteral(description))
        }

        private fun isLiteral(text: String): Boolean = try {
            parseAddress(text)
            true
        } catch (e: UnknownHostException) {
            false
        }

        private fun ipv6ModeOfRoutes(client: JSONObject): String? {
            val allowed = client.optJSONArray("allowed_ips") ?: return null
            val entries = (0 until allowed.length()).mapNotNull { allowed.opt(it) as? String }.filter { it.isNotEmpty() }
            if (entries.isEmpty()) return null
            if (entries.none(::isIpv6Default)) return "bypass"
            val issued = client.optString("client_ip").split(',').map { it.trim() }.filter { it.isNotEmpty() }.any(::isIpv6)
            return if (issued) "tunnel" else "block"
        }

        private fun isIpv6Default(entry: String): Boolean {
            val parts = entry.split('/')
            return parts.size == 2 && parts[1].trim().toIntOrNull() == 0 && isIpv6(entry)
        }

        private fun isIpv6(entry: String): Boolean = try {
            parseAddress(entry.split('/').first().trim()) is Inet6Address
        } catch (e: UnknownHostException) {
            false
        }
    }
}
