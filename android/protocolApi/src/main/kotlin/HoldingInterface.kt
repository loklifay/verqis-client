package io.verqis.client.protocol

import android.os.Build
import android.os.ParcelFileDescriptor
import io.verqis.client.protocol.InterfaceBuilder
import io.verqis.client.protocol.InterfaceSpec
import io.verqis.client.protocol.applyApps
import io.verqis.client.protocol.appsFrom
import io.verqis.client.protocol.globalRoutes
import io.verqis.client.util.Log
import io.verqis.client.util.Subnet
import org.json.JSONObject

private const val TAG = "HoldingInterface"

/** Documentation ranges: nothing on any network answers them. */
private val HOLD_ADDRESS_V4 = Subnet.of("192.0.2.1", 32)
private val HOLD_ADDRESS_V6 = Subnet.of("2001:db8::1", 128)

/**
 * The interface that keeps the network closed between one session and the next: the routes a
 * full tunnel takes, a resolver inside it, the applications of [config]'s lists, and nothing that
 * reads it. Lists that do not parse hold every application rather than none.
 */
fun holdingConfigOf(config: JSONObject?, ownPackage: String): InterfaceSpec = try {
    holding().apply { config?.let { appsFrom(it, ownPackage) } }.build()
} catch (e: Exception) {
    Log.w(TAG, "The application lists did not parse; holding every application: ${e.message}")
    holding().build()
}

private fun holding(): InterfaceSpec.Builder =
    InterfaceSpec.Builder(blocking = false, mtu = 0)
        .addAddress(HOLD_ADDRESS_V4)
        .addAddress(HOLD_ADDRESS_V6)
        .addResolver(HOLD_ADDRESS_V4.address)
        .globalRoutes()

/** Null where the consent is gone, as for any `establish`. */
fun InterfaceBuilder.establishHolding(spec: InterfaceSpec, session: String): ParcelFileDescriptor? {
    setSession(session)
    spec.addresses.forEach { addAddress(it.address, it.prefix) }
    spec.resolvers.forEach { addDnsServer(it) }
    spec.routes.filter { it.include }.forEach { addRoute(it.subnet.address, it.subnet.prefix) }
    applyApps(this, spec)
    setBlocking(false)
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) setMetered(false)
    return establish()
}
