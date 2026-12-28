import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/logging/app_logger.dart';
import 'dpapi_secret_key_store.dart';
import 'keychain_secret_key_store.dart';
import 'secure_store.dart';
import '../../core/file_paths.dart';

const AppLogger _logger = AppLogger('storage');

/// No plugin on Windows: the console binary needs the same key and has no
/// channel.
SecretKeyStore platformSecretKeyStore(Directory directory) => Platform.isWindows
    ? DpapiSecretKeyStore(directory)
    : const KeychainSecretKeyStore();

Future<Directory> platformSupportDirectory() =>
    getApplicationSupportDirectory();

/// Created if missing. For files the system reads back by path, such as the
/// tray and window `.ico`.
Future<Directory> platformSupportFolder(String name) async {
  final folder = Directory(
    pathIn((await platformSupportDirectory()).path, name),
  );
  await folder.create(recursive: true);
  return folder;
}

/// Null where the plugin has no implementation, as in a widget test.
Future<Directory?> platformSupportDirectoryOrNone() async {
  try {
    return await getApplicationSupportDirectory();
  } on MissingPluginException catch (error) {
    _logger.debug('No support directory on this host: $error');
    return null;
  } on PlatformException catch (error) {
    _logger.warning('The support directory was not answered', error);
    return null;
  }
}
