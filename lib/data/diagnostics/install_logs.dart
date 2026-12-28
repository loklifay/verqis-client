import 'dart:convert';
import 'dart:io';

import '../../core/logging/app_logger.dart';
import '../../domain/diagnostics/install_run.dart';

const AppLogger _logger = AppLogger('diagnostics');

/// `[3FF4:2634][2026-12-10T12:07:11]i001: ...`, in the machine's local time.
final RegExp _line = RegExp(
  r'^\[[0-9A-F]+:[0-9A-F]+\]\[(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)\]([iwea]\d{3}): (.*)$',
);
final RegExp _planAction = RegExp(r', action: (\w+)');
final RegExp _applied = RegExp(
  r'^Applied execute package: (.+), result: (0x[0-9a-fA-F]+),',
);
final RegExp _applyComplete = RegExp(
  r'^Apply complete, result: (0x[0-9a-fA-F]+), restart: (\w+)',
);
final RegExp _exitCode = RegExp(r'^Exit code: (0x[0-9a-fA-F]+)');
final RegExp _errorCode = RegExp(r'^Error (0x[0-9a-fA-F]+):');
final RegExp _bundleVersion = RegExp(r'^Variable: WixBundleVersion = (\S+)$');

/// A bundle run's own log, not the `_000_<package>` logs beside it.
final RegExp _runLog = RegExp(r'^Verqis_\d{14}\.log$');

/// How much of each end of a Burn log is read: the plan opens it and the
/// outcome closes it.
const int _installLogEnd = 256 * 1024;

/// Reads a Burn log as the service's `crashes.ParseInstall` does, null for
/// text that is not one.
InstallRun? parseInstallLog(String text) {
  DateTime? started;
  String? version;
  String? action;
  String? result;
  String? exit;
  String? failedPackage;
  String? error;
  String? restart;
  for (final raw in text.split('\n')) {
    final match = _line.firstMatch(raw.trimRight());
    if (match == null) continue;
    final code = match[2]!;
    final message = match[3]!;
    started ??= DateTime.tryParse(match[1]!);
    if (started == null) return null;
    switch (code) {
      case 'i200':
        action = _planAction.firstMatch(message)?[1] ?? action;
      case 'i319':
        if (_applied.firstMatch(message) case final applied?
            when failedPackage == null && applied[2] != '0x0') {
          failedPackage = applied[1];
        }
      case 'i399':
        if (_applyComplete.firstMatch(message) case final complete?) {
          result = complete[1];
          restart = complete[2];
        }
      case 'i007':
        exit = _exitCode.firstMatch(message)?[1] ?? exit;
      case 'i410':
        version = _bundleVersion.firstMatch(message)?[1] ?? version;
      case _ when code.startsWith('e') && error == null:
        error = _errorCode.firstMatch(message)?[1];
    }
  }
  if (started == null) return null;
  return InstallRun(
    started: started,
    version: version,
    action: action,
    result: result,
    exit: exit,
    failedPackage: failedPackage,
    error: error,
    restart: restart,
  );
}

/// The runs a person started by hand log to their own `%TEMP%`, which the
/// service neither reads nor should. Newest first.
Future<List<InstallRun>> readManualInstalls({
  String? directory,
  int limit = 3,
}) async {
  final where = directory ?? Platform.environment['TEMP'];
  if (where == null || where.isEmpty) return const [];
  try {
    final names = <String>[
      await for (final entry in Directory(where).list())
        if (entry is File && _runLog.hasMatch(_nameOf(entry.path))) entry.path,
    ]..sort((a, b) => _nameOf(b).compareTo(_nameOf(a)));
    final runs = <InstallRun>[];
    for (final path in names) {
      if (runs.length == limit) break;
      final String text;
      try {
        text = await readLogEnds(path, _installLogEnd);
      } on FormatException {
        // Not UTF-8, so not a log this Burn wrote.
        continue;
      }
      if (parseInstallLog(text) case final run?) runs.add(run);
    }
    return runs;
  } on FileSystemException catch (error, stackTrace) {
    _logger.warning('The install logs were not read', error, stackTrace);
    return const [];
  }
}

/// The whole file when it fits in twice [each] bytes, otherwise its first and
/// its last whole lines within [each] bytes apiece, as the service reads them.
Future<String> readLogEnds(String path, int each) async {
  final file = await File(path).open();
  try {
    final length = await file.length();
    if (length <= 2 * each) return utf8.decode(await file.read(length));
    final head = await file.read(each);
    await file.setPosition(length - each);
    final tail = await file.read(each);
    final tailStart = tail.indexOf(_lineBreak) + 1;
    return utf8.decode([
      ...head.sublist(0, head.lastIndexOf(_lineBreak) + 1),
      if (tailStart > 0) ...tail.sublist(tailStart),
    ]);
  } finally {
    await file.close();
  }
}

const int _lineBreak = 0x0A;

String _nameOf(String path) => path.split(RegExp(r'[\\/]')).last;
