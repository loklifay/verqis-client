package io.verqis.client

import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.verqis.client.flutter.DpiProbePlugin
import io.verqis.client.flutter.IconShortcut
import io.verqis.client.flutter.ImportPlugin
import io.verqis.client.flutter.InstallPlugin
import io.verqis.client.flutter.SystemPlugin
import io.verqis.client.flutter.TunnelPlugin
import io.verqis.client.flutter.UpdatePlugin
import io.verqis.client.util.Log
import io.verqis.client.util.UnderlyingNetwork
import io.verqis.client.util.removeFormerNames
import kotlin.concurrent.thread

private const val TAG = "MainActivity"

/** The Flutter window. The launcher reaches it through the aliases, which point here. */
class MainActivity : FlutterActivity() {

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        // The plugins of pub first.
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.plugins.add(TunnelPlugin())
        flutterEngine.plugins.add(ImportPlugin())
        flutterEngine.plugins.add(InstallPlugin())
        // One watch of the network for the engine, not one per plugin.
        val underlying = UnderlyingNetwork(applicationContext)
        flutterEngine.plugins.add(SystemPlugin(underlying))
        flutterEngine.plugins.add(DpiProbePlugin(underlying))
        flutterEngine.plugins.add(UpdatePlugin())
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val appContext = applicationContext
        thread(name = "LaunchChores") {
            try {
                IconShortcut.retarget(appContext)
            } catch (e: Exception) {
                Log.w(TAG, "The icon shortcut was not retargeted: ${e.javaClass.simpleName}")
            }
            MenuShortcut.publish(appContext)
            try {
                removeFormerNames(appContext)
            } catch (e: Exception) {
                Log.w(TAG, "The former names were not removed: ${e.javaClass.simpleName}")
            }
        }
    }
}
