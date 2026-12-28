// The release directory filled part by part as each is built and vouched for.

import 'dart:async';
import 'dart:io';

/// Names the parts still to come, one per line, gone once all are laid out.
const String pendingFile = 'PENDING';

final class ReleaseLayout {
  ReleaseLayout(this.output, Iterable<String> parts)
    : _pending = parts.toList();

  final Directory output;
  final List<String> _pending;
  Future<void> _last = Future<void>.value();

  List<String> get pending => List<String>.unmodifiable(_pending);

  /// What an earlier run of the same version never laid out stays owed.
  void begin() {
    output.createSync(recursive: true);
    final file = File('${output.path}/$pendingFile');
    if (file.existsSync()) {
      final owed = file.readAsLinesSync().where((line) => line.isNotEmpty);
      final planned = _pending.toSet();
      _pending.insertAll(0, <String>[
        for (final part in owed)
          if (!planned.contains(part)) part,
      ]);
    }
    _writePending();
  }

  /// Parts whose [collect] or [sum] fails stay pending.
  Future<void> lay(
    Iterable<String> parts,
    Future<void> Function() collect, {
    required Future<void> Function() sum,
  }) {
    final next = _last.then((_) async {
      await collect();
      await sum();
      _pending.removeWhere(parts.contains);
      _writePending();
    });
    _last = next.then((_) {}, onError: (Object _) {});
    return next;
  }

  void _writePending() {
    final file = File('${output.path}/$pendingFile');
    if (_pending.isNotEmpty) {
      writeAtomically(file, '${_pending.join('\n')}\n');
    } else if (file.existsSync()) {
      file.deleteSync();
    }
  }
}

/// A reader sees the old file or the new one, never half of either.
void writeAtomically(File file, String text) {
  File('${file.path}.tmp')
    ..writeAsStringSync(text)
    ..renameSync(file.path);
}

/// What `tools/build.ts` reads to say a part can be handed out.
String readyMark(String part, String path) => '::ready $part $path';
