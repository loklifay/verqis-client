import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/cli/tui/screen.dart';
import 'package:verqis_client/cli/tui/terminal.dart';
import 'package:verqis_client/cli/tui/text.dart';

final class _Screen extends TuiScreen {
  _Screen(this.rows);

  @override
  final List<TuiRow> rows;

  @override
  String get title => 'Verqis';

  @override
  List<String> get hints => const <String>['[q] Close'];

  @override
  Future<TuiOutcome> press(TuiPress press) async => TuiOutcome.stay;
}

final class _Counted extends TuiScreen {
  _Counted(this.shown);

  List<TuiRow> shown;
  int built = 0;

  @override
  List<TuiRow> get rows {
    built += 1;
    return shown;
  }

  @override
  String get title => 'Verqis';

  @override
  List<String> get hints => const <String>['[q] Close'];

  @override
  Future<TuiOutcome> press(TuiPress press) async => TuiOutcome.stay;
}

String _plain(String line) =>
    line.replaceAll(RegExp('\x1b\\[[0-9;?]*[A-Za-z]'), '');

void main() {
  final rows = <TuiRow>[
    const TuiRow.text('Connected'),
    TuiRow.blank,
    const TuiRow.section('Servers'),
    const TuiRow('Home', value: '203.0.113.10'),
    const TuiRow('Office', value: '198.51.100.4'),
  ];

  group('the cursor', () {
    test('does not stop on a line that only says something', () {
      final screen = _Screen(rows)..moveTo(0);

      expect(screen.rows[screen.cursor].label, 'Home');
    });

    test('walks past a heading', () {
      final screen = _Screen(rows)..moveTo(3);

      screen.move(-1);

      expect(screen.rows[screen.cursor].label, 'Home');
    });

    test('stops at the last line it can stop on', () {
      final screen = _Screen(rows)..moveTo(3);

      screen
        ..move(1)
        ..move(1);

      expect(screen.rows[screen.cursor].label, 'Office');
    });

    test('a screen with nothing to choose keeps the cursor at the top', () {
      final screen = _Screen(const <TuiRow>[TuiRow.text('Nothing')])..move(1);

      expect(screen.cursor, 0);
    });

    test('lands on the nearest line it can stop on between headings', () {
      const mixed = <TuiRow>[
        TuiRow.section('First'),
        TuiRow('One'),
        TuiRow.section('Second'),
        TuiRow('Two'),
        TuiRow.text('Last'),
      ];

      int from(int start, int index) =>
          (_Screen(mixed)
                ..cursor = start
                ..moveTo(index))
              .cursor;

      expect(
        [for (var index = -1; index < 6; index += 1) from(0, index)],
        [1, 1, 1, 3, 3, 3, 3],
      );
    });
  });

  group('the rows', () {
    test('are built once per move and once per frame', () {
      final screen = _Counted(rows)..moveTo(3);
      expect(screen.built, 1);

      renderScreen(screen, columns: 40, rows: 12);
      expect(screen.built, 2);

      _Counted(const <TuiRow>[]).moveTo(1);
      screen.move(1);
      expect(screen.built, 3);
    });

    test('are read again by the next frame', () {
      final screen = _Counted(rows);
      renderScreen(screen, columns: 40, rows: 12);

      screen.shown = const <TuiRow>[TuiRow.text('Disconnected')];
      final drawn = renderScreen(
        screen,
        columns: 40,
        rows: 12,
      ).map(_plain).toList();

      expect(drawn.any((line) => line.contains('Disconnected')), isTrue);
      expect(drawn.any((line) => line.contains('Home')), isFalse);
    });
  });

  group('a frame', () {
    List<String> frame({int rows = 12, int columns = 40, String? status}) =>
        renderScreen(
          _Screen(<TuiRow>[
            const TuiRow.text('Connected'),
            TuiRow.blank,
            const TuiRow.section('Servers'),
            const TuiRow('Home', value: '203.0.113.10'),
            const TuiRow('Office', value: '198.51.100.4'),
          ])..moveTo(3),
          columns: columns,
          rows: rows,
          status: status,
        );

    test('is exactly as tall as the console', () {
      expect(frame(rows: 12), hasLength(12));
    });

    test('carries the title, the rows and the keys', () {
      final drawn = frame().map(_plain).toList();

      expect(drawn.first.trim(), 'Verqis');
      expect(drawn.any((line) => line.contains('Connected')), isTrue);
      expect(drawn.any((line) => line.contains('203.0.113.10')), isTrue);
      expect(drawn.last, contains('[q] Close'));
    });

    test('the values line up under each other', () {
      final drawn = frame().map(_plain).toList();
      final home = drawn.firstWhere((line) => line.contains('203.0.113.10'));
      final office = drawn.firstWhere((line) => line.contains('198.51.100.4'));

      expect(home.indexOf('203'), office.indexOf('198'));
    });

    test('the line under the cursor is drawn the other way round', () {
      final drawn = frame();

      expect(
        drawn.firstWhere((line) => line.contains('Home')),
        startsWith('\x1b[7m'),
      );
    });

    test('what is said is said above the keys', () {
      final drawn = frame(status: 'Saved').map(_plain).toList();

      expect(drawn[drawn.length - 2], contains('Saved'));
    });

    test('a console too short to hold everything still draws the cursor', () {
      final drawn = frame(rows: 7).map(_plain).toList();

      expect(drawn, hasLength(7));
      expect(drawn.any((line) => line.contains('Home')), isTrue);
    });

    test('a narrow console cuts rather than wraps', () {
      final drawn = frame(columns: 20).map(_plain).toList();

      for (final line in drawn) {
        expect(displayWidth(line), lessThanOrEqualTo(20));
      }
    });
  });
}
