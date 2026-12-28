import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/theme/theme_providers.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../data/settings/preference_writes.dart';
import '../../domain/easter/tunnel_puzzle.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/brand_mark.dart';

part 'tunnel_game_screen.g.dart';

const String _levelKey = 'about.tunnelGameLevel';

/// The level reached, which is play and not a setting.
const Set<String> tunnelGamePreferenceKeys = <String>{_levelKey};

/// The game draws on a night of its own, whatever the theme: a dark accent
/// would vanish on it.
const Color _night = Color(0xFF070B16);
const Color _tile = Color(0xFF151C2E);
const Color _dim = Color(0xFF3A4560);
const Color _glow = Color(0xFF6EA8FF);
const Color _filter = Color(0xFFE5484D);
const Color _ink = Color(0xFFE8ECF4);

@Riverpod(keepAlive: true)
class TunnelGameLevel extends _$TunnelGameLevel {
  @override
  int build() => ref.watch(sharedPreferencesProvider).getInt(_levelKey) ?? 1;

  Future<void> reach(int level) async {
    if (level <= state) return;
    state = level;
    await ref.read(sharedPreferencesProvider).persistInt(_levelKey, level);
  }
}

/// Found by pressing the mark in About seven times. Nothing in it reaches
/// the network or the tunnel.
class TunnelGameScreen extends ConsumerStatefulWidget {
  const TunnelGameScreen({this.random, super.key});

  /// A seeded one makes the deals repeatable.
  final math.Random? random;

  @override
  ConsumerState<TunnelGameScreen> createState() => _TunnelGameScreenState();
}

class _TunnelGameScreenState extends ConsumerState<TunnelGameScreen> {
  late final math.Random _random = widget.random ?? math.Random();
  final FocusNode _board = FocusNode(debugLabel: 'tunnelGame');
  final FocusNode _next = FocusNode(debugLabel: 'tunnelGameNext');
  late TunnelPuzzle _puzzle = _deal();
  late List<int> _turns = List.filled(_puzzle.tiles.length, 0);
  late List<int> _dealt = _puzzle.tiles;
  PuzzleCell _cursor = const PuzzleCell(0, 0);

  TunnelPuzzle _deal() => TunnelPuzzle.deal(
    level: ref.read(tunnelGameLevelProvider),
    random: _random,
  );

  @override
  void dispose() {
    _board.dispose();
    _next.dispose();
    super.dispose();
  }

  void _turn(PuzzleCell cell) {
    if (_puzzle.solved) return;
    final next = _puzzle.turn(cell);
    setState(() {
      _cursor = cell;
      if (identical(next, _puzzle)) return;
      _puzzle = next;
      _turns[cell.row * _puzzle.size + cell.column]++;
    });
    if (next.solved) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _next.requestFocus();
      });
    }
  }

  Future<void> _advance() async {
    await ref
        .read(tunnelGameLevelProvider.notifier)
        .reach(ref.read(tunnelGameLevelProvider) + 1);
    if (!mounted) return;
    setState(() {
      _puzzle = _deal();
      _dealt = _puzzle.tiles;
      _turns = List.filled(_puzzle.tiles.length, 0);
      _cursor = const PuzzleCell(0, 0);
    });
    _board.requestFocus();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final size = _puzzle.size;
    final key = event.logicalKey;
    final move = switch (key) {
      LogicalKeyboardKey.arrowUp => Side.north,
      LogicalKeyboardKey.arrowRight => Side.east,
      LogicalKeyboardKey.arrowDown => Side.south,
      LogicalKeyboardKey.arrowLeft => Side.west,
      _ => null,
    };
    if (move != null) {
      final step = _cursor.step(move, size);
      if (step != null) setState(() => _cursor = step);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.numpadEnter) {
      _turn(_cursor);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final level = ref.watch(tunnelGameLevelProvider);
    final solved = _puzzle.solved;
    final lit = _puzzle.lit;
    final hud = context.typography.label.copyWith(
      color: _ink,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    return AppScreen(
      title: l10n.tunnelGameTitle,
      scrollable: false,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: ColoredBox(
          color: _night,
          child: Padding(
            padding: EdgeInsets.all(spacing.lg),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(l10n.tunnelGameLevel(level), style: hud),
                    Text(l10n.tunnelGameMoves(_puzzle.moves), style: hud),
                  ],
                ),
                SizedBox(height: spacing.sm),
                Text(
                  l10n.tunnelGameHelp,
                  textAlign: TextAlign.center,
                  style: context.typography.label.copyWith(
                    color: _ink.withValues(alpha: 0.7),
                  ),
                ),
                SizedBox(height: spacing.lg),
                Expanded(
                  child: Center(
                    child: Focus(
                      focusNode: _board,
                      autofocus: true,
                      onKeyEvent: _onKey,
                      child: _Board(
                        puzzle: _puzzle,
                        dealt: _dealt,
                        turns: _turns,
                        lit: lit,
                        cursor: _cursor,
                        onTurn: _turn,
                      ),
                    ),
                  ),
                ),
                SizedBox(height: spacing.lg),
                SizedBox(
                  height: 48,
                  child: solved
                      ? Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              l10n.tunnelGameSolved,
                              style: context.typography.subtitle.copyWith(
                                color: _glow,
                              ),
                            ),
                            SizedBox(width: spacing.lg),
                            AppButton(
                              label: l10n.tunnelGameNext,
                              focusNode: _next,
                              onPressed: () => _advance(),
                            ),
                          ],
                        )
                      : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Board extends StatelessWidget {
  const _Board({
    required this.puzzle,
    required this.dealt,
    required this.turns,
    required this.lit,
    required this.cursor,
    required this.onTurn,
  });

  final TunnelPuzzle puzzle;
  final List<int> dealt;
  final List<int> turns;
  final Set<PuzzleCell> lit;
  final PuzzleCell cursor;
  final ValueChanged<PuzzleCell> onTurn;

  @override
  Widget build(BuildContext context) {
    final size = puzzle.size;
    // Extra column each side: the mark before the first row, the server past the last.
    return LayoutBuilder(
      builder: (context, constraints) {
        final cell = math.min(
          constraints.maxWidth / (size + 2),
          constraints.maxHeight / size,
        );
        return SizedBox(
          width: cell * (size + 2),
          height: cell * size,
          child: Stack(
            children: [
              Positioned(
                left: 0,
                top: 0,
                width: cell,
                height: cell,
                child: Center(child: BrandMark(size: cell * 0.6)),
              ),
              Positioned(
                right: 0,
                bottom: 0,
                width: cell,
                height: cell,
                child: Icon(
                  AppIcons.server,
                  size: cell * 0.5,
                  color: puzzle.solved ? _glow : _ink,
                ),
              ),
              for (var row = 0; row < size; row++)
                for (var column = 0; column < size; column++)
                  Positioned(
                    left: cell * (column + 1),
                    top: cell * row,
                    width: cell,
                    height: cell,
                    child: _Tile(
                      row: row,
                      column: column,
                      openings: dealt[row * size + column],
                      turns: turns[row * size + column],
                      lit: lit.contains(PuzzleCell(row, column)),
                      focused: cursor == PuzzleCell(row, column),
                      onTap: () => onTurn(PuzzleCell(row, column)),
                    ),
                  ),
            ],
          ),
        );
      },
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.row,
    required this.column,
    required this.openings,
    required this.turns,
    required this.lit,
    required this.focused,
    required this.onTap,
  });

  final int row;
  final int column;

  /// As dealt: the turns since are drawn by rotating it.
  final int openings;
  final int turns;
  final bool lit;
  final bool focused;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final motion = context.motion;
    final blocked = openings == 0;
    return Semantics(
      button: !blocked,
      label: AppLocalizations.of(context).tunnelGameTile(row + 1, column + 1),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: blocked ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.all(2),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: blocked ? _filter.withValues(alpha: 0.75) : _tile,
              borderRadius: BorderRadius.circular(8),
              border: focused
                  ? Border.all(color: _ink.withValues(alpha: 0.8), width: 2)
                  : null,
            ),
            child: blocked
                ? null
                : AnimatedRotation(
                    turns: turns / 4,
                    duration: motion.isInstant ? Duration.zero : motion.select,
                    curve: motion.standard,
                    child: CustomPaint(
                      painter: _PipePainter(
                        openings: openings,
                        color: lit ? _glow : _dim,
                      ),
                      size: Size.infinite,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

class _PipePainter extends CustomPainter {
  const _PipePainter({required this.openings, required this.color});

  final int openings;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final pipe = Paint()
      ..color = color
      ..strokeWidth = size.shortestSide * 0.18
      ..strokeCap = StrokeCap.round;
    for (final side in Side.all) {
      if (openings & side == 0) continue;
      final end = switch (side) {
        Side.north => Offset(center.dx, 0),
        Side.east => Offset(size.width, center.dy),
        Side.south => Offset(center.dx, size.height),
        _ => Offset(0, center.dy),
      };
      canvas.drawLine(center, end, pipe);
    }
  }

  @override
  bool shouldRepaint(_PipePainter oldDelegate) =>
      oldDelegate.openings != openings || oldDelegate.color != color;
}
