import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:convert/convert.dart';
import 'package:dartssh2/src/kex/mlkem768.dart';
import 'package:pointycastle/export.dart';
import 'package:test/test.dart';

void main() {
  final vectors = jsonDecode(
    File('test/fixtures/mlkem768_acvp.json').readAsStringSync(),
  ) as Map<String, dynamic>;

  Uint8List bytes(Object? value) => Uint8List.fromList(hex.decode('$value'));
  String sha256(Uint8List data) => hex.encode(SHA256Digest().process(data));

  group('MLKem768 ACVP', () {
    for (final vector in (vectors['keyGen'] as List).cast<Map>()) {
      test('keyGen tcId ${vector['tcId']}', () {
        final (ek, dk) =
            MLKem768.generateKeyPair(bytes(vector['d']), bytes(vector['z']));
        expect(sha256(ek), (vector['ekSha256'] as String).toLowerCase());
        expect(sha256(dk), (vector['dkSha256'] as String).toLowerCase());
      });
    }

    for (final vector in (vectors['encapsulation'] as List).cast<Map>()) {
      test('encapsulation tcId ${vector['tcId']}', () {
        final (k, c) =
            MLKem768.encapsulate(bytes(vector['ek']), bytes(vector['m']));
        expect(k, bytes(vector['k']));
        expect(c, bytes(vector['c']));
      });
    }

    for (final vector in (vectors['decapsulation'] as List).cast<Map>()) {
      test('decapsulation tcId ${vector['tcId']} (${vector['reason']})', () {
        final k = MLKem768.decapsulate(bytes(vector['dk']), bytes(vector['c']));
        expect(k, bytes(vector['k']));
      });
    }
  });

  test('MLKem768 round trip', () {
    final d = Uint8List.fromList(List.generate(32, (i) => i));
    final z = Uint8List.fromList(List.generate(32, (i) => 255 - i));
    final m = Uint8List.fromList(List.generate(32, (i) => i * 7 & 0xff));
    final (ek, dk) = MLKem768.generateKeyPair(d, z);
    final (k, c) = MLKem768.encapsulate(ek, m);
    expect(MLKem768.decapsulate(dk, c), k);
  });
}
