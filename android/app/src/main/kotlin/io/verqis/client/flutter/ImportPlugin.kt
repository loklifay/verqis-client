package io.verqis.client.flutter

import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel
import io.verqis.client.ImportQueue
import io.verqis.client.Imported

internal const val IMPORT_CHANNEL = "io.verqis.client/import"
internal const val IMPORT_TEXT = "text"
internal const val IMPORT_SOURCE = "source"
internal const val IMPORT_TRUSTED = "trusted"

/** What came from outside, to Dart: a map of `text`, `source` and `trusted` for a text, a `byte[]` for a file. */
class ImportPlugin internal constructor(private val queue: ImportQueue) : FlutterPlugin, EventChannel.StreamHandler {

    constructor() : this(ImportQueue.process)

    private var channel: EventChannel? = null
    private var listener: ((Imported) -> Unit)? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = EventChannel(binding.binaryMessenger, IMPORT_CHANNEL).apply { setStreamHandler(this@ImportPlugin) }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        stopListening()
        channel?.setStreamHandler(null)
        channel = null
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        stopListening()
        val delivered: (Imported) -> Unit = { item ->
            when (item) {
                is Imported.Text -> events.success(
                    mapOf(IMPORT_TEXT to item.text, IMPORT_SOURCE to item.source, IMPORT_TRUSTED to item.trusted)
                )
                is Imported.File -> events.success(item.bytes)
            }
        }
        listener = delivered
        queue.listen(delivered)
    }

    override fun onCancel(arguments: Any?) = stopListening()

    private fun stopListening() {
        listener?.let(queue::stopListening)
        listener = null
    }
}
