import android.content.Context;
import io.flutter.embedding.engine.plugins.FlutterPlugin.FlutterPluginBinding;
import io.flutter.plugin.common.BinaryMessenger;

/** In Java because Kotlin refuses the null engine, which no JVM test can build and the plugin never reads. */
final class PluginBindings {
    private PluginBindings() {}

    static FlutterPluginBinding of(Context context, BinaryMessenger messenger) {
        return new FlutterPluginBinding(context, null, messenger, null, null, null, null);
    }
}
