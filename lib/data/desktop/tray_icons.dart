import 'dart:io';

import 'package:flutter/services.dart';

import '../../core/collections.dart';
import '../storage/platform_storage.dart';
import '../../core/file_paths.dart';

/// The tray reads its icon from disk, so the files are unpacked beside the app
/// data: `.ico` for `LoadImage`, `.svg` for a status notifier, which takes the
/// file name as the icon's name in the theme.
final class TrayIcons {
  const TrayIcons({required this.idle, required this.connected});

  final String idle;
  final String connected;

  static Future<TrayIcons> materialize() async {
    final directory = await platformSupportFolder('tray');
    final (idle, connected) = Platform.isWindows
        ? ('disconnected.ico', 'connected.ico')
        : (
            'io.verqis.client-tray-disconnected.svg',
            'io.verqis.client-tray-connected.svg',
          );
    return TrayIcons(
      idle: await _unpack(directory, idle),
      connected: await _unpack(directory, connected),
    );
  }

  static Future<String> _unpack(Directory directory, String name) async {
    final bytes = (await rootBundle.load('assets/tray/$name')).buffer
        .asUint8List();
    final file = File(pathIn(directory.path, name));
    if (!file.existsSync() || !listsEqual(await file.readAsBytes(), bytes)) {
      await file.writeAsBytes(bytes, flush: true);
    }
    return file.path;
  }
}
