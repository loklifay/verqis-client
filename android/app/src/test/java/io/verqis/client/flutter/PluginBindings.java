package io.verqis.client.flutter;

import android.content.Context;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.BinaryMessenger;

/** The engine is annotated non-null for Kotlin, but a plugin under test never touches it. */
public final class PluginBindings {
    private PluginBindings() {}

    public static FlutterPlugin.FlutterPluginBinding of(Context context, BinaryMessenger messenger) {
        return new FlutterPlugin.FlutterPluginBinding(context, null, messenger, null, null, null, null);
    }
}
