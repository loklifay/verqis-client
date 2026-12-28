import 'package:win32/win32.dart';
import 'package:win32_registry/win32_registry.dart';

/// Null where the key or access to it is missing. Opens rather than creates,
/// so a read never writes a key.
T? readRegistry<T>(
  PredefinedRegistryKey root,
  String path,
  T? Function(RegistryKey key) read, {
  required void Function(WindowsException error) onFailure,
}) {
  try {
    final key = root.open(path);
    try {
      return read(key);
    } finally {
      key.close();
    }
  } on WindowsException catch (error) {
    onFailure(error);
    return null;
  }
}

bool writeRegistry(
  PredefinedRegistryKey root,
  String path,
  void Function(RegistryKey key) write, {
  required void Function(WindowsException error, StackTrace stackTrace)
  onFailure,
}) {
  try {
    final key = root.create(path);
    try {
      write(key);
    } finally {
      key.close();
    }
    return true;
  } on WindowsException catch (error, stackTrace) {
    onFailure(error, stackTrace);
    return false;
  }
}
