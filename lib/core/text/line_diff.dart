/// Line differences shown the way `diff -u` shows them.
library;

import 'dart:math';
import 'dart:typed_data';

enum DiffLineKind { same, removed, added, skipped }

/// A [DiffLineKind.skipped] line stands for omitted unchanged lines.
typedef DiffLine = ({DiffLineKind kind, String text});

/// Empty when nothing changed. Null past [maxEdits], since memory grows with
/// its square. The common head and tail never reach the search.
List<DiffLine>? lineDiff(
  List<String> before,
  List<String> after, {
  int context = 3,
  int maxEdits = 1000,
}) {
  final shorter = min(before.length, after.length);
  var head = 0;
  while (head < shorter && before[head] == after[head]) {
    head++;
  }
  var tail = 0;
  while (tail < shorter - head &&
      before[before.length - 1 - tail] == after[after.length - 1 - tail]) {
    tail++;
  }

  final removed = before.sublist(head, before.length - tail);
  final added = after.sublist(head, after.length - tail);
  if (removed.isEmpty && added.isEmpty) return const [];

  final middle = removed.isEmpty || added.isEmpty
      ? [
          for (final line in removed) (kind: DiffLineKind.removed, text: line),
          for (final line in added) (kind: DiffLineKind.added, text: line),
        ]
      : _shortestEdit(removed, added, maxEdits);
  if (middle == null) return null;

  return _hunks([
    for (final line in before.take(head)) (kind: DiffLineKind.same, text: line),
    ...middle,
    for (final line in before.skip(before.length - tail))
      (kind: DiffLineKind.same, text: line),
  ], context);
}

/// Myers' O(ND) search, keeping every step's frontier for the walk back.
List<DiffLine>? _shortestEdit(List<String> a, List<String> b, int maxEdits) {
  final limit = min(a.length + b.length, maxEdits);
  final offset = limit + 1;
  final furthest = Int32List(2 * limit + 3);
  final trace = <Int32List>[];

  for (var step = 0; step <= limit; step++) {
    trace.add(
      Int32List.fromList(
        furthest.sublist(offset - step - 1, offset + step + 2),
      ),
    );
    for (var diagonal = -step; diagonal <= step; diagonal += 2) {
      var x =
          diagonal == -step ||
              (diagonal != step &&
                  furthest[offset + diagonal - 1] <
                      furthest[offset + diagonal + 1])
          ? furthest[offset + diagonal + 1]
          : furthest[offset + diagonal - 1] + 1;
      var y = x - diagonal;
      while (x < a.length && y < b.length && a[x] == b[y]) {
        x++;
        y++;
      }
      furthest[offset + diagonal] = x;
      if (x >= a.length && y >= b.length) return _walkBack(a, b, trace);
    }
  }
  return null;
}

List<DiffLine> _walkBack(
  List<String> a,
  List<String> b,
  List<Int32List> trace,
) {
  final reversed = <DiffLine>[];
  var x = a.length;
  var y = b.length;
  for (var step = trace.length - 1; step >= 0; step--) {
    final furthest = trace[step];
    final shift = step + 1;
    final diagonal = x - y;
    final previousDiagonal =
        diagonal == -step ||
            (diagonal != step &&
                furthest[diagonal - 1 + shift] < furthest[diagonal + 1 + shift])
        ? diagonal + 1
        : diagonal - 1;
    final previousX = furthest[previousDiagonal + shift];
    final previousY = previousX - previousDiagonal;

    while (x > previousX && y > previousY) {
      x--;
      y--;
      reversed.add((kind: DiffLineKind.same, text: a[x]));
    }
    if (step > 0) {
      if (x == previousX) {
        y--;
        reversed.add((kind: DiffLineKind.added, text: b[y]));
      } else {
        x--;
        reversed.add((kind: DiffLineKind.removed, text: a[x]));
      }
    }
    x = previousX;
    y = previousY;
  }
  return reversed.reversed.toList();
}

List<DiffLine> _hunks(List<DiffLine> script, int context) {
  final kept = List<bool>.filled(script.length, false);
  for (var index = 0; index < script.length; index++) {
    if (script[index].kind == DiffLineKind.same) continue;
    final last = min(script.length - 1, index + context);
    for (var near = max(0, index - context); near <= last; near++) {
      kept[near] = true;
    }
  }

  final hunks = <DiffLine>[];
  for (var index = 0; index < script.length; index++) {
    if (kept[index]) {
      hunks.add(script[index]);
    } else if (hunks.lastOrNull?.kind != DiffLineKind.skipped) {
      hunks.add((kind: DiffLineKind.skipped, text: ''));
    }
  }
  return hunks;
}
