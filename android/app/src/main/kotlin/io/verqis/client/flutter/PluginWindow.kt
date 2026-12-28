package io.verqis.client.flutter

import android.app.Activity
import android.app.Application
import android.os.Bundle
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.PluginRegistry

/** The window a plugin listens on: its listeners go on every window it takes and come off the one it leaves. */
internal class PluginWindow(
    private val permissions: PluginRegistry.RequestPermissionsResultListener,
    private val results: PluginRegistry.ActivityResultListener? = null,
    private val resumed: (() -> Unit)? = null
) {
    private var binding: ActivityPluginBinding? = null

    val activity: Activity?
        get() = binding?.activity

    private val lifecycle = object : Application.ActivityLifecycleCallbacks {
        override fun onActivityResumed(activity: Activity) {
            if (activity === binding?.activity) resumed?.invoke()
        }

        override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) {}
        override fun onActivityStarted(activity: Activity) {}
        override fun onActivityPaused(activity: Activity) {}
        override fun onActivityStopped(activity: Activity) {}
        override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) {}
        override fun onActivityDestroyed(activity: Activity) {}
    }

    fun take(next: ActivityPluginBinding) {
        release()
        binding = next
        results?.let(next::addActivityResultListener)
        next.addRequestPermissionsResultListener(permissions)
        if (resumed != null) next.activity.application.registerActivityLifecycleCallbacks(lifecycle)
    }

    fun release() {
        val current = binding ?: return
        results?.let(current::removeActivityResultListener)
        current.removeRequestPermissionsResultListener(permissions)
        if (resumed != null) current.activity.application.unregisterActivityLifecycleCallbacks(lifecycle)
        binding = null
    }
}
