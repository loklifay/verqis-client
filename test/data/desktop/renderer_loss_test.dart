import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/desktop/renderer_loss.dart';

void main() {
  group('rendererRestartsOf', () {
    test('a start of its own carries no restarts', () {
      expect(rendererRestartsOf(<String>['--tray']), 0);
    });

    test('reads the count a restart passed on', () {
      expect(
        rendererRestartsOf(<String>['--tray', '$rendererRestartsArgument=2']),
        2,
      );
    });

    test('a count that is not a number is none', () {
      expect(rendererRestartsOf(<String>['$rendererRestartsArgument=x']), 0);
    });
  });

  group('nextRendererRestart', () {
    test('a loss long after the start begins a new count', () {
      expect(
        nextRendererRestart(restarts: 2, uptime: const Duration(hours: 5)),
        1,
      );
    });

    test('a loss right after a restart adds to the count', () {
      expect(
        nextRendererRestart(restarts: 1, uptime: const Duration(seconds: 30)),
        2,
      );
    });

    test('the limit reached starts no further copy', () {
      expect(
        nextRendererRestart(
          restarts: rendererRestartLimit,
          uptime: const Duration(seconds: 30),
        ),
        isNull,
      );
    });
  });
}
