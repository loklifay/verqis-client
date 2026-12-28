import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:verqis_client/data/diagnostics/sealed_snapshot.dart';
import 'package:flutter_test/flutter_test.dart';

/// A pair whose private half a test holds, standing in for the developer's.
Future<({List<int> privateKey, List<int> publicKey})> testDiagnosticsKeys([
  int seed = 7,
]) async {
  final privateKey = List<int>.filled(32, seed);
  final keyPair = await X25519().newKeyPairFromSeed(privateKey);
  return (
    privateKey: privateKey,
    publicKey: (await keyPair.extractPublicKey()).bytes,
  );
}

const String _snapshot =
    '== Versions ==\nApp             2026.9.25\n'
    '== Network ==\nAdapter         Verqis 10.8.1.2\nСервер          Берлин\n';

void main() {
  group('the envelope', () {
    test('opens with the private key to the text that was sealed', () async {
      final keys = await testDiagnosticsKeys();
      final sealed = await sealDiagnostics(
        _snapshot,
        recipientPublicKey: keys.publicKey,
      );

      final opened = await openDiagnostics(sealed, privateKey: keys.privateKey);

      expect((opened as DiagnosticsOpened).text, _snapshot);
    });

    test(
      'says nothing of what it carries and names the key it is for',
      () async {
        final keys = await testDiagnosticsKeys();
        final sealed = await sealDiagnostics(
          _snapshot,
          recipientPublicKey: keys.publicKey,
        );

        final lines = sealed.trimRight().split('\n');
        expect(lines.first, envelopeBegin);
        expect(lines[1], 'v1 ${await diagnosticsKeyId(keys.publicKey)}');
        expect(lines.last, envelopeEnd);
        expect(lines.every((line) => line.length <= 76), isTrue);
        expect(sealed, isNot(contains('Verqis 10.8.1.2')));
        expect(sealed, isNot(contains('Берлин')));
      },
    );

    test('the same text seals differently every time', () async {
      final keys = await testDiagnosticsKeys();

      expect(
        await sealDiagnostics(_snapshot, recipientPublicKey: keys.publicKey),
        isNot(
          await sealDiagnostics(_snapshot, recipientPublicKey: keys.publicKey),
        ),
      );
    });

    test('the key shipped in the build is an X25519 public key', () {
      expect(base64.decode(diagnosticsPublicKey), hasLength(32));
    });
  });

  group('what a chat does to it', () {
    test('opens rewrapped, quoted and with talk around it', () async {
      final keys = await testDiagnosticsKeys();
      final sealed = await sealDiagnostics(
        _snapshot,
        recipientPublicKey: keys.publicKey,
      );
      final lines = sealed.trimRight().split('\n');
      final body = lines.sublist(2, lines.length - 1).join();
      final pasted = [
        'Here is what the screen gave me:',
        '> ${lines.first}',
        '>   ${lines[1]}',
        for (var start = 0; start < body.length; start += 40)
          '> ${body.substring(start, (start + 40).clamp(0, body.length))} ',
        '> ${lines.last}',
        'Thanks!',
      ].join('\r\n');

      final opened = await openDiagnostics(pasted, privateKey: keys.privateKey);

      expect((opened as DiagnosticsOpened).text, _snapshot);
    });

    test('text without the markers is not an envelope', () async {
      final keys = await testDiagnosticsKeys();

      expect(
        await openDiagnostics(_snapshot, privateKey: keys.privateKey),
        isA<DiagnosticsNotAnEnvelope>(),
      );
    });

    test('an unknown version is not read', () async {
      final keys = await testDiagnosticsKeys();
      final sealed = await sealDiagnostics(
        _snapshot,
        recipientPublicKey: keys.publicKey,
      );

      expect(
        await openDiagnostics(
          sealed.replaceFirst('\nv1 ', '\nv2 '),
          privateKey: keys.privateKey,
        ),
        isA<DiagnosticsNotAnEnvelope>(),
      );
    });
  });

  group('refusals', () {
    test('another key is named rather than failing to decrypt', () async {
      final ours = await testDiagnosticsKeys();
      final theirs = await testDiagnosticsKeys(9);
      final sealed = await sealDiagnostics(
        _snapshot,
        recipientPublicKey: theirs.publicKey,
      );

      final opened = await openDiagnostics(sealed, privateKey: ours.privateKey);

      opened as DiagnosticsOtherRecipient;
      expect(opened.sealedTo, await diagnosticsKeyId(theirs.publicKey));
      expect(opened.key, await diagnosticsKeyId(ours.publicKey));
    });

    test('a changed character in the body does not open', () async {
      final keys = await testDiagnosticsKeys();
      final sealed = await sealDiagnostics(
        _snapshot,
        recipientPublicKey: keys.publicKey,
      );
      final lines = sealed.split('\n');
      final line = lines[3];
      lines[3] = '${line[0] == 'A' ? 'B' : 'A'}${line.substring(1)}';

      expect(
        await openDiagnostics(lines.join('\n'), privateKey: keys.privateKey),
        isA<DiagnosticsTampered>(),
      );
    });

    test('an envelope cut short does not open', () async {
      final keys = await testDiagnosticsKeys();
      final sealed = await sealDiagnostics(
        _snapshot * 4,
        recipientPublicKey: keys.publicKey,
      );
      final lines = sealed.trimRight().split('\n');
      lines.removeAt(lines.length - 2);

      expect(
        await openDiagnostics(lines.join('\n'), privateKey: keys.privateKey),
        isNot(isA<DiagnosticsOpened>()),
      );
    });
  });
}
