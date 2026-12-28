package io.verqis.client.flutter

import android.content.Context
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.verqis.client.InstallService
import io.verqis.client.flutter.pigeon.InstallHostApi

class InstallPlugin : FlutterPlugin, InstallHostApi {

    private lateinit var context: Context

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        InstallHostApi.setUp(binding.binaryMessenger, this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        InstallHostApi.setUp(binding.binaryMessenger, null)
    }

    override fun show(title: String, text: String, step: Long, steps: Long) =
        InstallService.show(context, title, text, step.toInt(), steps.toInt())

    override fun failed(title: String, text: String) = InstallService.failed(context, title, text)

    override fun stop() = InstallService.stop(context)
}
