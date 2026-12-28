import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/cli/tui/logs_screen.dart';

import 'tui_harness.dart';

void main() {
  late TuiHarness harness;

  setUp(() => harness = TuiHarness());

  tearDown(() => harness.close());

  Future<void> openLogs() => harness.open(TuiLogsScreen(harness.app));

  List<String> linesOnScreen() => <String>[
    for (final line in harness.console.screen) line.trim(),
  ];

  test('an empty log says there is nothing in it', () async {
    await openLogs();

    expect(harness.console.text, contains(harness.strings.commonNothingFound));

    await harness.quit();
  });

  test('a service that is not there is said so', () async {
    harness.fixture.service.running = false;
    await openLogs();

    expect(
      harness.console.text,
      contains(harness.strings.failureTunnelServiceUnavailable),
    );

    await harness.quit();
  });

  test('a log longer than the screen opens at its end', () async {
    harness.fixture.service.log = <String>[
      for (var line = 1; line <= 80; line += 1) 'line $line',
    ];
    await openLogs();

    expect(linesOnScreen(), contains('line 80'));
    expect(linesOnScreen(), isNot(contains('line 1')));

    await harness.quit();
  });

  test('r reads the log again', () async {
    await openLogs();

    harness.fixture.service.log = <String>['fresh'];
    await harness.console.letter('r');

    expect(linesOnScreen(), contains('fresh'));

    await harness.quit();
  });
}
