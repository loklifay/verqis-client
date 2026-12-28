import 'dart:math' as math;

import 'package:meta/meta.dart';

/// The sides of a tile, as bits: a tile's openings are their union.
abstract final class Side {
  static const int north = 1;
  static const int east = 2;
  static const int south = 4;
  static const int west = 8;

  static const List<int> all = [north, east, south, west];

  static int opposite(int side) => switch (side) {
    north => south,
    east => west,
    south => north,
    _ => east,
  };
}

/// A quarter turn clockwise.
int turned(int openings) => ((openings << 1) | (openings >> 3)) & 0xF;

@immutable
final class PuzzleCell {
  const PuzzleCell(this.row, this.column);

  final int row;
  final int column;

  PuzzleCell? step(int side, int size) {
    final (row, column) = switch (side) {
      Side.north => (this.row - 1, this.column),
      Side.east => (this.row, this.column + 1),
      Side.south => (this.row + 1, this.column),
      _ => (this.row, this.column - 1),
    };
    if (row < 0 || column < 0 || row >= size || column >= size) return null;
    return PuzzleCell(row, column);
  }

  @override
  bool operator ==(Object other) =>
      other is PuzzleCell && other.row == row && other.column == column;

  @override
  int get hashCode => Object.hash(row, column);
}

/// A square of pipe tiles. The tunnel enters the top left tile from the west
/// and leaves the bottom right one to the east, and a blocked tile is a
/// filter nothing passes. Zero openings mark a blocked tile.
@immutable
final class TunnelPuzzle {
  const TunnelPuzzle._(this.size, this.tiles, this.moves);

  /// A level is solvable as dealt: a path is laid first and only then turned
  /// at random.
  factory TunnelPuzzle.deal({required int level, required math.Random random}) {
    final size = sizeOf(level);
    final path = _walk(size, random);
    final tiles = List<int>.filled(size * size, 0);
    for (final (index, cell) in path.indexed) {
      final before = index == 0 ? null : path[index - 1];
      final after = index == path.length - 1 ? null : path[index + 1];
      tiles[cell.row * size + cell.column] =
          (before == null ? Side.west : _sideTowards(cell, before)) |
          (after == null ? Side.east : _sideTowards(cell, after));
    }
    final onPath = path.toSet();
    final filters = math.min(size * size ~/ 6, 1 + level ~/ 2);
    var placed = 0;
    for (var index = 0; index < tiles.length; index++) {
      final cell = PuzzleCell(index ~/ size, index % size);
      if (onPath.contains(cell)) continue;
      if (placed < filters && random.nextInt(4) == 0) {
        placed++;
        continue;
      }
      tiles[index] = random.nextBool()
          ? Side.north | Side.south
          : Side.north | Side.east;
    }
    for (var index = 0; index < tiles.length; index++) {
      for (var turn = random.nextInt(4); turn > 0; turn--) {
        tiles[index] = turned(tiles[index]);
      }
    }
    final dealt = TunnelPuzzle._(size, List.unmodifiable(tiles), 0);
    // A deal that happens to be solved already is no puzzle.
    return dealt.solved ? dealt.turn(PuzzleCell(0, 0)).withMoves(0) : dealt;
  }

  /// Four tiles a side at first, one more every third level, eight at most.
  static int sizeOf(int level) => math.min(8, 4 + (level - 1) ~/ 3);

  final int size;
  final List<int> tiles;
  final int moves;

  int openingsAt(PuzzleCell cell) => tiles[cell.row * size + cell.column];

  bool blocked(PuzzleCell cell) => openingsAt(cell) == 0;

  TunnelPuzzle turn(PuzzleCell cell) {
    if (blocked(cell)) return this;
    final next = [...tiles];
    final index = cell.row * size + cell.column;
    next[index] = turned(next[index]);
    return TunnelPuzzle._(size, List.unmodifiable(next), moves + 1);
  }

  TunnelPuzzle withMoves(int moves) => TunnelPuzzle._(size, tiles, moves);

  /// Every tile the tunnel reaches from its entrance through matching ends.
  Set<PuzzleCell> get lit {
    const start = PuzzleCell(0, 0);
    if (openingsAt(start) & Side.west == 0) return const {};
    final reached = <PuzzleCell>{start};
    final waiting = [start];
    while (waiting.isNotEmpty) {
      final cell = waiting.removeLast();
      final openings = openingsAt(cell);
      for (final side in Side.all) {
        if (openings & side == 0) continue;
        final next = cell.step(side, size);
        if (next == null || reached.contains(next)) continue;
        if (openingsAt(next) & Side.opposite(side) == 0) continue;
        reached.add(next);
        waiting.add(next);
      }
    }
    return reached;
  }

  bool get solved {
    final exit = PuzzleCell(size - 1, size - 1);
    return openingsAt(exit) & Side.east != 0 && lit.contains(exit);
  }
}

int _sideTowards(PuzzleCell from, PuzzleCell to) =>
    switch ((to.row - from.row, to.column - from.column)) {
      (-1, _) => Side.north,
      (1, _) => Side.south,
      (_, 1) => Side.east,
      _ => Side.west,
    };

/// The way from the top left to the bottom right through a random maze over
/// the whole board: a spanning tree has one path between any two tiles, and
/// building it is linear where a free search is not.
List<PuzzleCell> _walk(int size, math.Random random) {
  const start = PuzzleCell(0, 0);
  final parents = <PuzzleCell, PuzzleCell>{};
  final visited = {start};
  final stack = [start];
  while (stack.isNotEmpty) {
    final cell = stack.last;
    final next = [
      for (final side in _shuffled(random))
        if (cell.step(side, size) case final step? when !visited.contains(step))
          step,
    ];
    if (next.isEmpty) {
      stack.removeLast();
      continue;
    }
    final chosen = next.first;
    visited.add(chosen);
    parents[chosen] = cell;
    stack.add(chosen);
  }
  final path = [PuzzleCell(size - 1, size - 1)];
  while (path.last != start) {
    path.add(parents[path.last] ?? start);
  }
  return path.reversed.toList();
}

List<int> _shuffled(math.Random random) => [...Side.all]..shuffle(random);
