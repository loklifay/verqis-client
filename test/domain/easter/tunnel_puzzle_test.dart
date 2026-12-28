import 'dart:math' as math;

import 'package:verqis_client/domain/easter/tunnel_puzzle.dart';
import 'package:flutter_test/flutter_test.dart';

/// Walks the tunnel from its entrance, turning each tile to open towards
/// where it came from. Every tile has two openings, so the way on is the other.
bool _solvable(TunnelPuzzle puzzle) {
  final exit = PuzzleCell(puzzle.size - 1, puzzle.size - 1);
  bool walk(PuzzleCell cell, int entered, Set<PuzzleCell> visited) {
    var openings = puzzle.openingsAt(cell);
    for (var turn = 0; turn < 4; turn++, openings = turned(openings)) {
      if (openings & entered == 0) continue;
      final out = openings & ~entered;
      if (cell == exit && out == Side.east) return true;
      final next = cell.step(out, puzzle.size);
      if (next == null || visited.contains(next) || puzzle.blocked(next)) {
        continue;
      }
      if (walk(next, Side.opposite(out), {...visited, next})) return true;
    }
    return false;
  }

  const start = PuzzleCell(0, 0);
  return walk(start, Side.west, {start});
}

final class _CountingRandom implements math.Random {
  _CountingRandom(this._inner);

  final math.Random _inner;
  int draws = 0;

  @override
  bool nextBool() {
    draws++;
    return _inner.nextBool();
  }

  @override
  double nextDouble() {
    draws++;
    return _inner.nextDouble();
  }

  @override
  int nextInt(int max) {
    draws++;
    return _inner.nextInt(max);
  }
}

void main() {
  group('the tunnel puzzle', () {
    test('turns a tile a quarter clockwise', () {
      expect(turned(Side.north | Side.east), Side.east | Side.south);
      expect(turned(Side.west | Side.north), Side.north | Side.east);
      expect(turned(Side.north | Side.south), Side.east | Side.west);
    });

    test('grows a tile every third level up to eight', () {
      expect(TunnelPuzzle.sizeOf(1), 4);
      expect(TunnelPuzzle.sizeOf(4), 5);
      expect(TunnelPuzzle.sizeOf(100), 8);
    });

    test('is dealt unsolved and solvable', () {
      for (var seed = 0; seed < 20; seed++) {
        final puzzle = TunnelPuzzle.deal(level: 1, random: math.Random(seed));

        expect(puzzle.solved, isFalse, reason: 'seed $seed');
        expect(puzzle.moves, 0);
        expect(_solvable(puzzle), isTrue, reason: 'seed $seed');
      }
    });

    test('deals a large board solvable, in a few draws a tile', () {
      for (var seed = 0; seed < 50; seed++) {
        final random = _CountingRandom(math.Random(seed));
        final puzzle = TunnelPuzzle.deal(level: 30, random: random);
        expect(puzzle.size, 8);
        expect(_solvable(puzzle), isTrue, reason: 'seed $seed');
        expect(puzzle.blocked(const PuzzleCell(0, 0)), isFalse);
        expect(puzzle.blocked(const PuzzleCell(7, 7)), isFalse);
        expect(
          random.draws,
          lessThanOrEqualTo(16 * puzzle.size * puzzle.size),
          reason: 'a search that backtracks freely draws far more, seed $seed',
        );
      }
    });

    test('leaves a filter as it is and counts the turns', () {
      final puzzle = TunnelPuzzle.deal(level: 9, random: math.Random(4));
      final filter = [
        for (var row = 0; row < puzzle.size; row++)
          for (var column = 0; column < puzzle.size; column++)
            if (puzzle.blocked(PuzzleCell(row, column)))
              PuzzleCell(row, column),
      ].first;

      expect(puzzle.turn(filter), same(puzzle));
      expect(puzzle.turn(const PuzzleCell(0, 0)).moves, 1);
    });
  });
}
