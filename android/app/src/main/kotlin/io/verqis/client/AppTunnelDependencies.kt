package io.verqis.client

import android.content.Context
import io.verqis.client.awg.LocalRouter
import io.verqis.client.awg.XrayDoor
import io.verqis.client.ikev2.Ikev2
import io.verqis.client.ikev2.releaseIkev2Profile
import io.verqis.client.ikev2.stopProvisionedIkev2
import io.verqis.client.protocol.TunnelEngine
import io.verqis.client.protocol.TunnelState
import io.verqis.client.service.LocationPoint
import io.verqis.client.service.TunnelDependencies
import io.verqis.client.util.Log
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

private const val TAG = "AppTunnelDependencies"

/** What the tunnel services of this process use from the rest of the app. */
class AppTunnelDependencies(context: Context) : TunnelDependencies {

    private val location = LocationOverride(context, CoroutineScope(SupervisorJob() + Dispatchers.IO))

    /** One at a time, so outside apps hear the states in the order they were written. */
    private val externalScope = CoroutineScope(SupervisorJob() + Dispatchers.IO.limitedParallelism(1))

    override fun localEngine(): TunnelEngine = LocalRouter()

    override fun ikev2Engine(): TunnelEngine = Ikev2()

    override fun xrayDoor(context: Context): XrayDoor = XrayEntryDoor(context)

    override fun startLocation(context: Context, point: LocationPoint) {
        location.point = point
        location.start()
    }

    override fun stopLocation(context: Context) = location.stop()

    override fun stateWritten(context: Context) = context.refreshConnectionWidget()

    override fun externalState(context: Context, state: TunnelState) {
        externalScope.launch {
            try {
                if (ExternalControlStore.get().enabled) context.sendExternalState(state)
            } catch (e: RuntimeException) {
                Log.e(TAG, "The external state was not sent: ${e.javaClass.simpleName}")
            }
        }
    }

    override fun removeIkev2Profile(context: Context) {
        releaseIkev2Profile(context)
    }

    override fun stopIkev2Profile(context: Context) = stopProvisionedIkev2(context)
}
