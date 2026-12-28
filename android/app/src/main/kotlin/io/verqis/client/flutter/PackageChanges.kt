package io.verqis.client.flutter

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import io.verqis.client.flutter.pigeon.PackageChangesStreamHandler
import io.verqis.client.flutter.pigeon.PigeonEventSink
import io.verqis.client.service.registerInternalReceiver
import io.verqis.client.service.unregisterInternalReceiver

/** The packages installed, removed or updated while Dart listens, nothing is watched otherwise. */
internal class PackageChanges(private val context: Context) : PackageChangesStreamHandler() {

    private var receiver: BroadcastReceiver? = null

    override fun onListen(p0: Any?, sink: PigeonEventSink<String>) {
        stop()
        receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                changedPackage(intent)?.let(sink::success)
            }
        }.also {
            context.registerInternalReceiver(
                it,
                Intent.ACTION_PACKAGE_ADDED,
                Intent.ACTION_PACKAGE_REMOVED,
                Intent.ACTION_PACKAGE_REPLACED,
                scheme = "package"
            )
        }
    }

    override fun onCancel(p0: Any?) = stop()

    fun stop() {
        receiver?.let(context::unregisterInternalReceiver)
        receiver = null
    }
}

/** An update also removes and adds the package, each marked replacing: only its REPLACED is told. */
internal fun changedPackage(intent: Intent): String? {
    if (intent.action != Intent.ACTION_PACKAGE_REPLACED && intent.getBooleanExtra(Intent.EXTRA_REPLACING, false)) {
        return null
    }
    return intent.data?.schemeSpecificPart
}
