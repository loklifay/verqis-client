package io.verqis.client.util

import android.net.IpPrefix
import android.net.LinkAddress
import android.net.LinkProperties
import android.net.NetworkCapabilities
import android.net.RouteInfo
import java.net.InetAddress
import org.robolectric.util.ReflectionHelpers
import org.robolectric.util.ReflectionHelpers.ClassParameter

/** The setters and constructors below are hidden from the SDK, not from the tests' framework. */
internal fun linkProperties(
    addresses: List<String> = listOf("192.168.1.10/24"),
    mtu: Int = 1500,
    resolvers: List<String> = listOf("192.168.1.1"),
    gateways: List<String> = emptyList(),
    interfaceName: String? = null
): LinkProperties {
    val properties = LinkProperties()
    addresses.forEach {
        val address = ReflectionHelpers.callConstructor(
            LinkAddress::class.java,
            ClassParameter.from(String::class.java, it)
        )
        call(properties, "addLinkAddress", ClassParameter.from(LinkAddress::class.java, address))
    }
    resolvers.forEach {
        call(properties, "addDnsServer", ClassParameter.from(InetAddress::class.java, parseAddress(it)))
    }
    gateways.forEach {
        val route = ReflectionHelpers.callConstructor(
            RouteInfo::class.java,
            ClassParameter.from(InetAddress::class.java, parseAddress(it))
        )
        call(properties, "addRoute", ClassParameter.from(RouteInfo::class.java, route))
    }
    call(properties, "setMtu", ClassParameter.from(Int::class.java, mtu))
    interfaceName?.let { call(properties, "setInterfaceName", ClassParameter.from(String::class.java, it)) }
    return properties
}

internal fun LinkProperties.withNat64Prefix(prefix: String): LinkProperties = apply {
    val value = ReflectionHelpers.callConstructor(IpPrefix::class.java, ClassParameter.from(String::class.java, prefix))
    call(this, "setNat64Prefix", ClassParameter.from(IpPrefix::class.java, value))
}

private fun call(target: Any, method: String, vararg arguments: ClassParameter<*>) {
    ReflectionHelpers.callInstanceMethod<Any?>(target, method, *arguments)
}

internal fun capabilities(
    validated: Boolean = true,
    captivePortal: Boolean = false,
    vpn: Boolean = false,
    wifi: Boolean = false,
    metered: Boolean = true
): NetworkCapabilities {
    val built = NetworkCapabilities()
    val capabilities = buildList {
        add(NetworkCapabilities.NET_CAPABILITY_INTERNET)
        if (validated) add(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
        if (!metered) add(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
        if (captivePortal) add(NetworkCapabilities.NET_CAPABILITY_CAPTIVE_PORTAL)
    }
    capabilities.forEach { call(built, "addCapability", ClassParameter.from(Int::class.java, it)) }
    if (vpn) call(built, "addTransportType", ClassParameter.from(Int::class.java, NetworkCapabilities.TRANSPORT_VPN))
    if (wifi) call(built, "addTransportType", ClassParameter.from(Int::class.java, NetworkCapabilities.TRANSPORT_WIFI))
    return built
}
