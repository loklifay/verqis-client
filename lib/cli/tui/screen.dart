import 'package:meta/meta.dart';

import 'terminal.dart';
import 'text.dart';

@immutable
final class TuiRow {
  const TuiRow(this.label, {this.value = '', this.selectable = true});

  const TuiRow.section(this.label) : value = '', selectable = false;

  const TuiRow.text(this.label, {this.value = ''}) : selectable = false;

  static const TuiRow blank = TuiRow.text('');

  final String label;
  final String value;
  final bool selectable;
}

sealed class TuiOutcome {
  const TuiOutcome();

  static const TuiOutcome stay = TuiStay();
  static const TuiOutcome pop = TuiPop();
  static const TuiOutcome quit = TuiQuit();

  static TuiOutcome push(TuiScreen screen) => TuiPush(screen);
}

final class TuiStay extends TuiOutcome {
  const TuiStay();
}

final class TuiPop extends TuiOutcome {
  const TuiPop();
}

final class TuiQuit extends TuiOutcome {
  const TuiQuit();
}

final class TuiPush extends TuiOutcome {
  const TuiPush(this.screen);

  final TuiScreen screen;
}

/// Screens own their state and cursor. The loop only draws and dispatches.
abstract class TuiScreen {
  int cursor = 0;

  String get title;

  List<TuiRow> get rows;

  List<String> get hints;

  /// Called on open and whenever what it shows may have changed.
  Future<void> load() async {}

  /// Movement and leaving are handled by the loop before this is called.
  Future<TuiOutcome> press(TuiPress press);

  /// The right arrow. The loop handles the left one for every screen.
  Future<TuiOutcome> forward() async => TuiOutcome.stay;

  /// Redraw once a second.
  bool get ticks => false;

  void onNotification(String method, Map<String, Object?> params) {}

  void moveTo(int index) {
    final rows = this.rows;
    final selectable = <int>[
      for (var row = 0; row < rows.length; row += 1)
        if (rows[row].selectable) row,
    ];
    if (selectable.isEmpty) {
      cursor = 0;
      return;
    }
    cursor = index.clamp(selectable.first, selectable.last);
    if (rows[cursor].selectable) return;
    final forward = index > selectable.first;
    cursor = forward
        ? selectable.firstWhere(
            (row) => row > index,
            orElse: () => selectable.last,
          )
        : selectable.lastWhere(
            (row) => row < index,
            orElse: () => selectable.first,
          );
  }

  void move(int by) => moveTo(cursor + by);
}

List<String> renderScreen(
  TuiScreen screen, {
  required int columns,
  required int rows,
  String? status,
}) {
  final width = columns.clamp(20, 200);
  final body = screen.rows;
  final labels = body
      .where((row) => row.value.isNotEmpty)
      .map((row) => displayWidth(row.label))
      .fold(0, (widest, length) => length > widest ? length : widest);
  String lineOf(TuiRow row) => row.value.isEmpty
      ? row.label
      : '${pad(row.label, labels + 2)}${row.value}';

  final room = rows - 4;
  final first = body.length <= room
      ? 0
      : (screen.cursor - room ~/ 2).clamp(0, body.length - room);
  final visible = body.skip(first).take(room > 0 ? room : 0).toList();

  return <String>[
    bold(pad(screen.title, width)),
    dim('─' * width),
    for (final (index, row) in visible.indexed)
      first + index == screen.cursor && row.selectable
          ? reverse(pad(lineOf(row), width))
          : truncate(lineOf(row), width),
    for (var index = visible.length; index < room; index += 1) '',
    if (status != null) yellow(truncate(status, width)) else '',
    dim(truncate(screen.hints.join('  '), width)),
  ];
}
