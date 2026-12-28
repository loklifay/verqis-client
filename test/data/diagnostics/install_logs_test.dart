import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/diagnostics/install_logs.dart';
import 'package:verqis_client/domain/diagnostics/install_run.dart';

void main() {
  /// The service's own fixtures, so both readers answer to one log.
  const fixtures = '../verqis-service/internal/crashes/testdata';
  final noService = File('$fixtures/install_ok.log').existsSync()
      ? false
      : 'no service beside this repository';
  String fixture(String name) => File('$fixtures/$name').readAsStringSync();

  test('a run that went through reads its version, action and result', () {
    expect(
      parseInstallLog(fixture('install_ok.log')),
      InstallRun(
        started: DateTime(2026, 12, 10, 12, 7, 11),
        version: '26.12.801',
        action: 'Install',
        result: '0x0',
        exit: '0x0',
        restart: 'None',
      ),
    );
  }, skip: noService);

  test('a failed run names the package and the error', () {
    final run = parseInstallLog(fixture('install_failed.log'))!;

    expect(run.failedPackage, 'VerqisPackage');
    expect(run.error, '0x80070643');
    expect(run.result, '0x80070643');
    expect(run.exit, '0x80070643');
  }, skip: noService);

  test('text that is no Burn log is refused', () {
    expect(parseInstallLog('panic: no\n'), isNull);
  });

  test('runs are read newest first without the package logs', () async {
    final directory = await Directory.systemTemp.createTemp('installs');
    addTearDown(() => directory.delete(recursive: true));
    final ok = fixture('install_ok.log');
    final failed = fixture('install_failed.log');
    for (final (name, content) in [
      ('Verqis_20261201080000.log', ok),
      ('Verqis_20261210120711.log', failed),
      ('Verqis_20261210120711_000_VerqisPackage.log', ok),
      ('Verqis_20261210120715.elevated.log', ok),
      ('Verqis_20261105100000.log', ok),
      ('Other_20261211000000.log', ok),
    ]) {
      await File('${directory.path}/$name').writeAsString(content);
    }

    final runs = await readManualInstalls(directory: directory.path, limit: 2);

    expect(runs.map((run) => run.failedPackage), ['VerqisPackage', null]);
  }, skip: noService);

  test('a run log far past its usual size is read by its ends', () async {
    final directory = await Directory.systemTemp.createTemp('installs');
    addTearDown(() => directory.delete(recursive: true));
    final lines = const LineSplitter().convert(fixture('install_ok.log'));
    await _writeSparse(
      '${directory.path}/Verqis_20261210120711.log',
      500 << 20,
      start: '${lines.take(4).join('\n')}\n',
      end: '\n${lines.skip(4).join('\n')}\n',
    );

    final runs = await readManualInstalls(directory: directory.path);

    expect(runs, [parseInstallLog(fixture('install_ok.log'))]);
  }, skip: noService);

  test('the ends of a large file are its first and last whole lines', () async {
    final directory = await Directory.systemTemp.createTemp('ends');
    addTearDown(() => directory.delete(recursive: true));
    final path = '${directory.path}/big.log';
    await _writeSparse(
      path,
      500 << 20,
      start: 'the first\npart of',
      end: '\nthe last\n',
    );

    expect(await readLogEnds(path, 64), 'the first\nthe last\n');
  });

  test('a folder that is not there gives no runs', () async {
    expect(
      await readManualInstalls(directory: '${Directory.systemTemp.path}/none'),
      isEmpty,
    );
  });
}

/// [size] bytes, zeros between [start] and [end], without the disk space: NTFS
/// writes every zero before the end of a file it was not told is sparse.
Future<void> _writeSparse(
  String path,
  int size, {
  required String start,
  required String end,
}) async {
  await File(path).create();
  if (Platform.isWindows) {
    final marked = await Process.run('fsutil', ['sparse', 'setflag', path]);
    expect(marked.exitCode, 0, reason: '${marked.stdout}${marked.stderr}');
  }
  final file = await File(path).open(mode: FileMode.writeOnly);
  try {
    await file.writeString(start);
    await file.setPosition(size - end.length);
    await file.writeString(end);
  } finally {
    await file.close();
  }
  expect(await File(path).length(), size);
}
