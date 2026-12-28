import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

import '../../core/file_paths.dart';

/// Mirrors `Runner.rc`, from which `path_provider_windows` builds the path.
/// The console binary has no such resource. A test guards the pair.
const String windowsCompanyName = 'io.verqis';
const String windowsProductName = 'verqis_client';

/// `getApplicationSupportDirectory()` without the plugin, created if missing.
Directory windowsSupportDirectory() {
  final directory = Directory(
    pathIn(pathIn(_roamingAppData(), windowsCompanyName), windowsProductName),
  );
  if (!directory.existsSync()) directory.createSync(recursive: true);
  return directory;
}

/// `FOLDERID_RoamingAppData`, which `win32` exports as a Dart-side struct.
const String _roamingAppDataFolderId = '{3EB685DB-65F9-4CF6-A03A-E3EF65729F3D}';

String _roamingAppData() {
  final folderId = calloc<GUID>()..ref.setGUID(_roamingAppDataFolderId);
  try {
    final path = SHGetKnownFolderPath(folderId, KF_FLAG_DEFAULT, null);
    try {
      return path.toDartString();
    } finally {
      CoTaskMemFree(path.cast());
    }
  } finally {
    free(folderId);
  }
}
