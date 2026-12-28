/// Registers nothing: a call that still reaches the plugin on Windows meets
/// `MissingPluginException`, which every caller already handles.
final class SecureStorageWindowsNone {
  static void registerWith() {}
}
