package io.verqis.client.protocol

import android.content.pm.PackageManager
import android.net.IpPrefix
import android.net.Network
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import androidx.annotation.RequiresApi
import io.verqis.client.util.Log
import java.net.InetAddress

private const val TAG = "InterfaceBuilder"

/** The part of [VpnService.Builder] a session uses, so the rules above it run without a device. */
interface InterfaceBuilder {
    fun setSession(name: String)
    fun addAddress(address: InetAddress, prefix: Int)
    fun addDnsServer(address: InetAddress)
    fun addRoute(address: InetAddress, prefix: Int)

    @RequiresApi(Build.VERSION_CODES.TIRAMISU)
    fun excludeRoute(address: InetAddress, prefix: Int)

    /** Throws [PackageManager.NameNotFoundException] for a package not on the device. */
    fun addAllowedApplication(packageName: String)

    /** Throws [PackageManager.NameNotFoundException] for a package not on the device. */
    fun addDisallowedApplication(packageName: String)

    fun setMtu(mtu: Int)
    fun allowFamily(family: Int)
    fun setBlocking(blocking: Boolean)

    /** Null is the default network. */
    fun setUnderlyingNetworks(networks: Array<Network>?)

    @RequiresApi(Build.VERSION_CODES.Q)
    fun setMetered(metered: Boolean)

    /** Null when consent is missing or was revoked. */
    fun establish(): ParcelFileDescriptor?
}

class SystemInterfaceBuilder(private val builder: VpnService.Builder) : InterfaceBuilder {
    override fun setSession(name: String) {
        builder.setSession(name)
    }

    override fun addAddress(address: InetAddress, prefix: Int) {
        builder.addAddress(address, prefix)
    }

    override fun addDnsServer(address: InetAddress) {
        builder.addDnsServer(address)
    }

    override fun addRoute(address: InetAddress, prefix: Int) {
        builder.addRoute(address, prefix)
    }

    @RequiresApi(Build.VERSION_CODES.TIRAMISU)
    override fun excludeRoute(address: InetAddress, prefix: Int) {
        builder.excludeRoute(IpPrefix(address, prefix))
    }

    override fun addAllowedApplication(packageName: String) {
        builder.addAllowedApplication(packageName)
    }

    override fun addDisallowedApplication(packageName: String) {
        builder.addDisallowedApplication(packageName)
    }

    override fun setMtu(mtu: Int) {
        builder.setMtu(mtu)
    }

    override fun allowFamily(family: Int) {
        builder.allowFamily(family)
    }

    override fun setBlocking(blocking: Boolean) {
        builder.setBlocking(blocking)
    }

    override fun setUnderlyingNetworks(networks: Array<Network>?) {
        builder.setUnderlyingNetworks(networks)
    }

    @RequiresApi(Build.VERSION_CODES.Q)
    override fun setMetered(metered: Boolean) {
        builder.setMetered(metered)
    }

    override fun establish(): ParcelFileDescriptor? = builder.establish()
}

/**
 * The app lists of [spec], returning the packages skipped as not on the device: an app chosen once
 * and removed since must not keep the tunnel down. Blocked apps are already in the lists.
 */
fun applyApps(builder: InterfaceBuilder, spec: InterfaceSpec): Set<String> {
    val skipped = mutableSetOf<String>()
    for (packageName in spec.includedApps) {
        if (!added(packageName, builder::addAllowedApplication)) skipped += packageName
    }
    for (packageName in spec.excludedApps) {
        if (!added(packageName, builder::addDisallowedApplication)) skipped += packageName
    }
    return skipped
}

private inline fun added(packageName: String, add: (String) -> Unit): Boolean = try {
    add(packageName)
    true
} catch (e: PackageManager.NameNotFoundException) {
    Log.w(TAG, "An app of the split list is not installed and is skipped")
    false
}
