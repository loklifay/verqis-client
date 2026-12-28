import 'dart:io';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/logging/app_logger.dart';
import 'package:flutter_test/flutter_test.dart';

const AppLogger _logger = AppLogger('tunnel');

const AppFailure _expected = TunnelFailure(
  TunnelFailureReason.permissionDenied,
);

const AppFailure _unexpected = TunnelFailure(TunnelFailureReason.engineStopped);

void main() {
  late bool wasEnabled;
  late LogLevel wasMinimum;
  late bool wasMirroring;

  setUp(() {
    wasEnabled = AppLogger.enabled;
    wasMinimum = AppLogger.minimumLevel;
    wasMirroring = AppLogger.mirrorToLogcat;
    AppLogger.clearRecent();
    AppLogger.enabled = true;
    AppLogger.minimumLevel = LogLevel.debug;
    AppLogger.mirrorToLogcat = false;
  });

  tearDown(() {
    AppLogger.clearRecent();
    AppLogger.enabled = wasEnabled;
    AppLogger.minimumLevel = wasMinimum;
    AppLogger.mirrorToLogcat = wasMirroring;
  });

  group('the level a failure is written at', () {
    test('is info when the world said no', () {
      _logger.failure('The tunnel was not raised', _expected);

      expect(AppLogger.recent.single, contains(' [info] tunnel:'));
      expect(
        AppLogger.recent.single,
        contains('TunnelFailure.permissionDenied'),
      );
    });

    test('is a warning when an assumption did not hold', () {
      _logger.failure('The tunnel was not raised', _unexpected);

      expect(AppLogger.recent.single, contains(' [warning] tunnel:'));
    });

    test('decides what a release build keeps', () {
      AppLogger.minimumLevel = LogLevel.warning;

      _logger
        ..failure('The world said no', _expected)
        ..failure('An assumption did not hold', _unexpected);

      expect(AppLogger.recent, hasLength(1));
      expect(AppLogger.recent.single, contains('An assumption did not hold'));
    });
  });

  group('a line of the log', () {
    test('starts with the moment in UTC, as the service writes its own', () {
      final before = DateTime.now().toUtc();

      _logger.info('The tunnel was raised');

      final line = AppLogger.recent.single;
      expect(line, matches(r'^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3} '));
      final written = DateTime.parse('${line.substring(0, 23)}Z');
      expect(written.difference(before).inSeconds.abs(), lessThan(5));
    });
  });

  group('the list the snapshot reads', () {
    test('holds the unexpected failures and nothing else', () {
      _logger
        ..failure('The world said no', _expected)
        ..failure('An assumption did not hold', _unexpected);

      expect(AppLogger.unexpected.single.scope, 'tunnel');
      expect(
        AppLogger.unexpected.single.failure,
        'TunnelFailure.engineStopped',
      );
      expect(AppLogger.unexpectedCount, 1);
    });

    test('is kept with the log switched off', () {
      AppLogger.enabled = false;

      _logger.failure('An assumption did not hold', _unexpected);

      expect(AppLogger.recent, isEmpty);
      expect(AppLogger.unexpected, hasLength(1));
    });

    test('keeps the tail and goes on counting past it', () {
      for (var written = 0; written < 60; written++) {
        _logger.failure('Number $written', _unexpected);
      }

      expect(AppLogger.unexpected, hasLength(50));
      expect(AppLogger.unexpectedCount, 60);
    });

    test('goes when the log is cleared', () {
      _logger.failure('An assumption did not hold', _unexpected);

      AppLogger.clearRecent();

      expect(AppLogger.unexpected, isEmpty);
      expect(AppLogger.unexpectedCount, 0);
    });
  });

  group('the logcat mirror', () {
    test('carries each kept line to stdout when on', () {
      final sink = _FakeStdout();
      AppLogger.mirrorToLogcat = true;

      IOOverrides.runZoned(
        () => _logger.info('The tunnel was raised'),
        stdout: () => sink,
      );

      expect(sink.lines.single, AppLogger.recent.single);
      expect(
        sink.lines.single,
        contains(' [info] tunnel: The tunnel was raised'),
      );
    });

    test('writes nothing to stdout when off', () {
      final sink = _FakeStdout();
      AppLogger.mirrorToLogcat = false;

      IOOverrides.runZoned(
        () => _logger.info('The tunnel was raised'),
        stdout: () => sink,
      );

      expect(sink.lines, isEmpty);
    });
  });
}

class _FakeStdout implements Stdout {
  final List<String> lines = <String>[];

  @override
  void writeln([Object? object = '']) => lines.add('$object');

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
