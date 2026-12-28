import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:convert/convert.dart';
import 'package:dartssh2/src/kex/sntrup761.dart';
import 'package:pointycastle/export.dart';
import 'package:test/test.dart';

/// The NIST PQC `rng.c` AES-256 CTR DRBG that the draft's test driver draws
/// its randomness from.
class _NistDrbg {
  _NistDrbg(Uint8List entropy) {
    _update(entropy);
  }

  var _key = Uint8List(32);
  var _v = Uint8List(16);

  void _increment() {
    for (var j = 15; j >= 0; j--) {
      if (_v[j] == 0xff) {
        _v[j] = 0;
      } else {
        _v[j]++;
        break;
      }
    }
  }

  Uint8List _block() {
    final aes = AESEngine()..init(true, KeyParameter(_key));
    final out = Uint8List(16);
    aes.processBlock(_v, 0, out, 0);
    return out;
  }

  void _update(Uint8List? provided) {
    final temp = Uint8List(48);
    for (var i = 0; i < 3; i++) {
      _increment();
      temp.setRange(16 * i, 16 * i + 16, _block());
    }
    if (provided != null) {
      for (var i = 0; i < 48; i++) {
        temp[i] ^= provided[i];
      }
    }
    _key = Uint8List.fromList(temp.sublist(0, 32));
    _v = Uint8List.fromList(temp.sublist(32));
  }

  Uint8List call(int length) {
    final out = Uint8List(length);
    var offset = 0;
    while (offset < length) {
      _increment();
      final block = _block();
      final take = length - offset < 16 ? length - offset : 16;
      out.setRange(offset, offset + take, block);
      offset += take;
    }
    _update(null);
    return out;
  }
}

void main() {
  final vectors = (jsonDecode(
    File('test/fixtures/sntrup761_kat.json').readAsStringSync(),
  ) as Map<String, dynamic>)['vectors'] as List;

  Uint8List bytes(Object? value) => Uint8List.fromList(hex.decode('$value'));

  group('Sntrup761 KAT', () {
    for (final (index, vector) in vectors.cast<Map>().indexed) {
      test('NIST DRBG count $index', () {
        final random = _NistDrbg(bytes(vector['seed']));
        final (pk, sk) = Sntrup761.generateKeyPair(random.call);
        expect(pk, bytes(vector['pk']));
        expect(sk, bytes(vector['sk']));
        final (k, ct) = Sntrup761.encapsulate(pk, random.call);
        expect(ct, bytes(vector['ct']));
        expect(k, bytes(vector['k']));
        expect(Sntrup761.decapsulate(sk, ct), bytes(vector['k']));
      });
    }
  });

  test('Sntrup761 rejects a modified ciphertext implicitly', () {
    final random = _NistDrbg(Uint8List(48));
    final (pk, sk) = Sntrup761.generateKeyPair(random.call);
    final (ss, ct) = Sntrup761.encapsulate(pk, random.call);
    ct[0] ^= 1;
    final rejected = Sntrup761.decapsulate(sk, ct);
    expect(rejected, hasLength(32));
    expect(rejected, isNot(ss));
  });
}
