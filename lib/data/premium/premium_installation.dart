import 'dart:io';

import '../../core/errors.dart';
import '../../core/ids.dart';
import '../../core/logging/app_logger.dart';
import '../storage/secure_store.dart';

const AppLogger _logger = AppLogger('premium');

final RegExp _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

/// This installation as the gateway counts devices: one random UUID, made on
/// first use and kept in [file]. Throws a [StorageFailure] when it cannot be
/// read or kept: the gateway would count another device beside the kept one.
Future<String> readPremiumInstallation(File file) async {
  try {
    if (await file.exists()) {
      final kept = (await file.readAsString()).trim();
      if (_uuid.hasMatch(kept)) return kept;
    }
  } on FileSystemException catch (error) {
    _logger.warning('The installation id could not be read', error);
    throw StorageFailure(
      StorageFailureReason.unreadable,
      detail: systemCodeOf(error),
    );
  }
  final made = newUuid();
  try {
    await file.parent.create(recursive: true);
    await file.writeAsString(made, flush: true);
  } on FileSystemException catch (error) {
    _logger.warning('The installation id could not be kept', error);
    throw StorageFailure(
      StorageFailureReason.writeFailed,
      detail: systemCodeOf(error),
    );
  }
  return made;
}
