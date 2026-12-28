import 'dart:convert';

import '../../core/logging/app_logger.dart';
import '../../domain/connection/start_guard.dart';
import '../config/json_read.dart';

const AppLogger _logger = AppLogger('settings');

String encodeStartRecord(StartRecord record) => jsonEncode(<String, Object?>{
  'failures': record.failures,
  'server': ?record.serverId,
  'raisingSince': ?record.raisingSince?.millisecondsSinceEpoch,
});

/// Unreadable reads as clean: a lost count costs one failed start at most.
StartRecord decodeStartRecord(String? stored) {
  if (stored == null) return StartRecord.clean;
  final Object? decoded;
  try {
    decoded = jsonDecode(stored);
  } on FormatException catch (error) {
    _logger.warning('The start record cannot be read', error);
    return StartRecord.clean;
  }
  if (decoded is! Map<String, Object?>) return StartRecord.clean;
  final since = readInt(decoded, 'raisingSince');
  return StartRecord(
    failures: readInt(decoded, 'failures') ?? 0,
    serverId: readString(decoded, 'server'),
    raisingSince: since == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(since),
  );
}
