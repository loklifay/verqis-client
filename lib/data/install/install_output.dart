import 'package:flutter/foundation.dart';

import '../../core/text/ansi.dart';

/// The last lines a server printed during the current step, apart from the
/// progress so that only the panel showing them rebuilds per chunk.
final class InstallOutput {
  InstallOutput({this.capacity = 200, this.mark});

  final int capacity;

  /// Restyles a line by what it says, for output of a known program.
  final AnsiLine Function(AnsiLine)? mark;

  final ValueNotifier<List<AnsiLine>> _lines = ValueNotifier<List<AnsiLine>>(
    const <AnsiLine>[],
  );
  final List<AnsiLine> _complete = <AnsiLine>[];

  /// The unfinished line without what a carriage return has rewritten.
  String _partial = '';

  /// What [_partial] starts with.
  AnsiStyle _style = AnsiStyle.plain;

  @visibleForTesting
  int get pendingLength => _partial.length;

  ValueListenable<List<AnsiLine>> get lines => _lines;

  void startStep() {
    _complete.clear();
    _partial = '';
    _style = AnsiStyle.plain;
    _lines.value = const <AnsiLine>[];
  }

  /// A carriage return rewrites its line, as Docker's progress does.
  void add(String chunk) {
    final pieces = '$_partial$chunk'.split('\n');
    _partial = pieces.removeLast();
    for (final piece in pieces) {
      final (line, next) = readAnsiLine(piece, start: _style);
      _style = next;
      if (line.text.trim().isNotEmpty) _complete.add(_marked(line));
    }
    if (_complete.length > capacity) {
      _complete.removeRange(0, _complete.length - capacity);
    }
    final (open, tail) = readOpenAnsiLine(_partial, start: _style);
    _partial = _partial.substring(tail.offset);
    _style = tail.style;
    _lines.value = List<AnsiLine>.unmodifiable([
      ..._complete,
      if (open.text.trim().isNotEmpty) _marked(open),
    ]);
  }

  AnsiLine _marked(AnsiLine line) => mark?.call(line) ?? line;

  void dispose() => _lines.dispose();
}
