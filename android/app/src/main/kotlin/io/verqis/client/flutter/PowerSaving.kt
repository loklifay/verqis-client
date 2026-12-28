package io.verqis.client.flutter

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.PowerManager
import androidx.core.content.getSystemService
import io.verqis.client.flutter.pigeon.PigeonEventSink
import io.verqis.client.flutter.pigeon.PowerSavingStreamHandler
import io.verqis.client.service.registerInternalReceiver
import io.verqis.client.service.unregisterInternalReceiver

/** Whether the system saves power: told on listening, then at each change while Dart listens. */
internal class PowerSaving(private val context: Context) : PowerSavingStreamHandler() {

    private var receiver: BroadcastReceiver? = null

    override fun onListen(p0: Any?, sink: PigeonEventSink<Boolean>) {
        stop()
        val power = context.getSystemService<PowerManager>() ?: return
        sink.success(power.isPowerSaveMode)
        receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                sink.success(power.isPowerSaveMode)
            }
        }.also {
            context.registerInternalReceiver(it, PowerManager.ACTION_POWER_SAVE_MODE_CHANGED)
        }
    }

    override fun onCancel(p0: Any?) = stop()

    fun stop() {
        receiver?.let(context::unregisterInternalReceiver)
        receiver = null
    }
}
