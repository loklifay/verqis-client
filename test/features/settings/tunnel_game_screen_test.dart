import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/app_themes.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/accent.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/domain/easter/tunnel_puzzle.dart';
import 'package:verqis_client/features/settings/tunnel_game_screen.dart';
import 'package:verqis_client/l10n/app_localizations.dart';

/// The turns that lay the dealt path, found by walking it from the entrance.
List<PuzzleCell> _solution(TunnelPuzzle puzzle) {
  final exit = PuzzleCell(puzzle.size - 1, puzzle.size - 1);
  List<PuzzleCell>? walk(
    PuzzleCell cell,
    int entered,
    Set<PuzzleCell> visited,
  ) {
    var openings = puzzle.openingsAt(cell);
    for (var turn = 0; turn < 4; turn++, openings = turned(openings)) {
      if (openings & entered == 0) continue;
      final out = openings & ~entered;
      final here = [for (var press = 0; press < turn; press++) cell];
      if (cell == exit && out == Side.east) return here;
      final next = cell.step(out, puzzle.size);
      if (next == null || visited.contains(next) || puzzle.blocked(next)) {
        continue;
      }
      final rest = walk(next, Side.opposite(out), {...visited, next});
      if (rest != null) return [...here, ...rest];
    }
    return null;
  }

  return walk(const PuzzleCell(0, 0), Side.west, {const PuzzleCell(0, 0)}) ??
      const [];
}

void main() {
  late ProviderContainer container;

  Future<void> pump(WidgetTester tester) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildAppTheme(
            palette: builtInPalette(BuiltInTheme.dark, AccentSettings.neutral),
          ),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: TunnelGameScreen(random: math.Random(1)),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a laid tunnel moves on to the next level', (tester) async {
    await pump(tester);
    final puzzle = TunnelPuzzle.deal(level: 1, random: math.Random(1));

    for (final cell in _solution(puzzle)) {
      await tester.tap(
        find.bySemanticsLabel('Tile ${cell.row + 1}, ${cell.column + 1}'),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();

    expect(find.text('The tunnel is laid'), findsOneWidget);
    await tester.tap(find.text('Next level'));
    await tester.pumpAndSettle();
    expect(container.read(tunnelGameLevelProvider), 2);
    expect(find.text('Level 2'), findsOneWidget);
  });

  testWidgets('the keys move the frame and turn the entrance under it', (
    tester,
  ) async {
    await pump(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();

    expect(find.text('Turns: 1'), findsOneWidget);
  });
}
