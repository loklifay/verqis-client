@TestOn('vm')
library;

import 'dart:io';

import 'package:verqis_client/data/install/patches/pq_psk_ledger.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../posix_shell.dart';

const String _ledger = '''
ephemeral EPHEMERAL= OWNER=
retired OWNER= 1000 500
retired GONE= 7 3
''';

const String _transfer = '''
OWNER=\t100\t50
EPHEMERAL=\t4000\t2000
NEIGHBOUR=\t9\t1
''';

void main() {
  test('the ledger names who stands in for whom and what went before', () {
    final ledger = PqPskLedger.parse(_ledger);

    expect(ledger.owners, {'EPHEMERAL=': 'OWNER='});
    expect(ledger.retired['OWNER='], (received: 1000, sent: 500));
    expect(ledger.folded, {'OWNER=', 'GONE='});
    expect(PqPskLedger.parse('').isEmpty, isTrue);
  });

  test('an ephemeral peer is counted under the key it stands in for', () {
    final folded = PqPskLedger.parse(_ledger).fold(parseTransfer(_transfer));

    expect(folded['OWNER='], (received: 5100, sent: 2550));
    expect(folded['NEIGHBOUR='], (received: 9, sent: 1));
    expect(folded['GONE='], (received: 7, sent: 3));
    expect(folded.containsKey('EPHEMERAL='), isFalse);
  });

  test('the transfer of every interface reads the same way', () {
    expect(parseTransfer('awg0\tKEY=\t12\t34\n'), {
      'KEY=': (received: 12, sent: 34),
    });
  });

  final String? shell = posixShell();
  final Map<String, String>? toolchain = shellEnvironment(shell);

  test('the fold in the shell agrees with this one', () async {
    final sandbox = Directory.systemTemp.createTempSync('pqpsk-fold');
    addTearDown(() => sandbox.deleteSync(recursive: true));
    File('${sandbox.path}/ledger').writeAsStringSync(_ledger);
    File('${sandbox.path}/transfer').writeAsStringSync(_transfer);
    File('${sandbox.path}/fold.awk').writeAsStringSync(pqPskFoldProgram);

    final result = await Process.run(
      shell ?? 'sh',
      ['-c', 'awk -f fold.awk ledger transfer | sort'],
      workingDirectory: sandbox.path,
      environment: toolchain,
    );

    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect('${result.stdout}'.replaceAll('\r', '').trim().split('\n'), [
      'GONE=\t7\t3\t1',
      'NEIGHBOUR=\t9\t1\t0',
      'OWNER=\t5100\t2550\t1',
    ]);
  }, skip: shellSkip(shell));
}
