import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// UMAC as specified in RFC 4418, with AES-128 as the block cipher.
///
/// NH relies on the wrapping 64-bit integers of the Dart VM, so this does not
/// run on the web.
class Umac {
  Umac(Uint8List key, this.tagLength)
      : assert(tagLength == 4 ||
            tagLength == 8 ||
            tagLength == 12 ||
            tagLength == 16) {
    if (key.length != 16) {
      throw ArgumentError.value(key.length, 'key', 'must be 16 bytes');
    }
    final iterations = tagLength ~/ 4;
    final l1Key = _kdf(key, 1, 1024 + (iterations - 1) * 16);
    _l1Key = Uint32List(l1Key.length ~/ 4);
    for (var i = 0; i < _l1Key.length; i++) {
      _l1Key[i] = _uint32(l1Key, 4 * i);
    }
    final l2Key = _kdf(key, 2, iterations * 24);
    final l3Key1 = _kdf(key, 3, iterations * 64);
    final l3Key2 = _kdf(key, 4, iterations * 4);
    for (var i = 0; i < iterations; i++) {
      _k64.add(_bigUint(l2Key, 24 * i, 8) & _mask64);
      _k128.add(_bigUint(l2Key, 24 * i + 8, 16) & _mask128);
      _l3Key1.add([
        for (var j = 0; j < 8; j++)
          (_bigUint(l3Key1, 64 * i + 8 * j, 8) % _p36).toInt(),
      ]);
      _l3Key2.add(_uint32(l3Key2, 4 * i));
    }
    _pdf = AESEngine()..init(true, KeyParameter(_kdf(key, 0, 16)));
  }

  final int tagLength;

  late final Uint32List _l1Key;
  final _k64 = <BigInt>[];
  final _k128 = <BigInt>[];
  final _l3Key1 = <List<int>>[];
  final _l3Key2 = <int>[];
  late final AESEngine _pdf;

  /// RFC 4418 section 4.1, UMAC.
  Uint8List tag(Uint8List message, Uint8List nonce) {
    final result = _pad(nonce);
    for (var i = 0; i < tagLength ~/ 4; i++) {
      final hash = _uhashIteration(i, message);
      for (var j = 0; j < 4; j++) {
        result[4 * i + j] ^= (hash >> (24 - 8 * j)) & 0xff;
      }
    }
    return result;
  }

  /// RFC 4418 section 3.3, PDF.
  Uint8List _pad(Uint8List nonce) {
    if (nonce.isEmpty || nonce.length > 16) {
      throw ArgumentError.value(nonce.length, 'nonce', 'must be 1-16 bytes');
    }
    final block = Uint8List(16)..setAll(0, nonce);
    var index = 0;
    if (tagLength == 4 || tagLength == 8) {
      final mask = tagLength == 4 ? 3 : 1;
      index = nonce.last & mask;
      block[nonce.length - 1] ^= index;
    }
    final t = Uint8List(16);
    _pdf.processBlock(block, 0, t, 0);
    if (tagLength == 4 || tagLength == 8) {
      final start = index * tagLength;
      return Uint8List.fromList(t.sublist(start, start + tagLength));
    }
    return Uint8List.fromList(t.sublist(0, tagLength));
  }

  /// One iteration of RFC 4418 section 5.1, UHASH: four bytes of the hash.
  int _uhashIteration(int iteration, Uint8List message) {
    final l1 = _l1Hash(iteration * 4, message);
    final BigInt l2;
    if (message.length <= 1024) {
      l2 = BigInt.from(l1[0]).toUnsigned(64);
    } else {
      l2 = _l2Hash(iteration, l1);
    }
    return _l3Hash(iteration, l2);
  }

  /// RFC 4418 section 5.2, L1-HASH over NH, with the key offset by
  /// [keyOffset] words for each iteration.
  List<int> _l1Hash(int keyOffset, Uint8List message) {
    final chunks = message.isEmpty ? 1 : (message.length + 1023) ~/ 1024;
    final result = <int>[];
    for (var chunk = 0; chunk < chunks; chunk++) {
      final start = chunk * 1024;
      final end = start + 1024 < message.length ? start + 1024 : message.length;
      final length = end - start;
      final padded = length == 0 ? 32 : (length + 31) ~/ 32 * 32;
      final words = Uint32List(padded ~/ 4);
      for (var i = 0; i < length; i++) {
        words[i >> 2] |= message[start + i] << (8 * (i & 3));
      }
      var y = 0;
      for (var i = 0; i < words.length; i += 8) {
        for (var j = 0; j < 4; j++) {
          final a = (words[i + j] + _l1Key[keyOffset + i + j]) & 0xffffffff;
          final b =
              (words[i + j + 4] + _l1Key[keyOffset + i + j + 4]) & 0xffffffff;
          y += a * b;
        }
      }
      result.add(y + length * 8);
    }
    return result;
  }

  /// RFC 4418 section 5.3, L2-HASH: returns the 128-bit integer.
  BigInt _l2Hash(int iteration, List<int> l1) {
    const wordsUnder64 = (1 << 17) ~/ 8;
    final words = [for (final word in l1) BigInt.from(word).toUnsigned(64)];
    if (words.length <= wordsUnder64) {
      return _poly(_p64, _maxWord64, _k64[iteration], words);
    }
    final y = _poly(
        _p64, _maxWord64, _k64[iteration], words.sublist(0, wordsUnder64));
    final rest = <int>[];
    for (final word in words.sublist(wordsUnder64)) {
      for (var shift = 56; shift >= 0; shift -= 8) {
        rest.add(((word >> shift) & _byteMask).toInt());
      }
    }
    rest.add(0x80);
    while (rest.length % 16 != 0) {
      rest.add(0);
    }
    final words128 = [y];
    for (var i = 0; i < rest.length; i += 16) {
      words128.add(_bigUint(Uint8List.fromList(rest), i, 16));
    }
    return _poly(_p128, _maxWord128, _k128[iteration], words128);
  }

  static BigInt _poly(BigInt p, BigInt maxWordRange, BigInt k, List<BigInt> m) {
    final offset = (BigInt.one << p.bitLength) - p;
    final marker = p - BigInt.one;
    var y = BigInt.one;
    for (final word in m) {
      if (word >= maxWordRange) {
        y = (k * y + marker) % p;
        y = (k * y + (word - offset)) % p;
      } else {
        y = (k * y + word) % p;
      }
    }
    return y;
  }

  /// RFC 4418 section 5.4, L3-HASH.
  int _l3Hash(int iteration, BigInt m) {
    final keys = _l3Key1[iteration];
    var y = 0;
    for (var i = 0; i < 8; i++) {
      final word = ((m >> (112 - 16 * i)) & _shortMask).toInt();
      y = (y + word * keys[i]) % _p36Int;
    }
    return (y & 0xffffffff) ^ _l3Key2[iteration];
  }

  /// RFC 4418 section 3.2, KDF.
  static Uint8List _kdf(Uint8List key, int index, int length) {
    final aes = AESEngine()..init(true, KeyParameter(key));
    final out = Uint8List((length + 15) ~/ 16 * 16);
    final block = Uint8List(16);
    for (var i = 1; i <= out.length ~/ 16; i++) {
      final view = ByteData.sublistView(block);
      view.setUint64(0, index);
      view.setUint64(8, i);
      aes.processBlock(block, 0, out, 16 * (i - 1));
    }
    return Uint8List.sublistView(out, 0, length);
  }

  static int _uint32(Uint8List bytes, int offset) =>
      ByteData.sublistView(bytes).getUint32(offset);

  static BigInt _bigUint(Uint8List bytes, int offset, int length) {
    var result = BigInt.zero;
    for (var i = 0; i < length; i++) {
      result = (result << 8) | BigInt.from(bytes[offset + i]);
    }
    return result;
  }
}

final _p36 = BigInt.from(0xffffffffb);
const _p36Int = 0xffffffffb;
final _p64 = (BigInt.one << 64) - BigInt.from(59);
final _p128 = (BigInt.one << 128) - BigInt.from(159);
final _maxWord64 = (BigInt.one << 64) - (BigInt.one << 32);
final _maxWord128 = (BigInt.one << 128) - (BigInt.one << 96);
final _mask64 = BigInt.parse('01ffffff01ffffff', radix: 16);
final _mask128 = BigInt.parse('01ffffff01ffffff01ffffff01ffffff', radix: 16);
final _byteMask = BigInt.from(0xff);
final _shortMask = BigInt.from(0xffff);

/// `umac-64@openssh.com` and `umac-128@openssh.com` behind the [Mac]
/// interface the transport feeds: it writes the 32-bit packet sequence number
/// first and the packet after it, and UMAC takes that number as its nonce,
/// widened to 64 bits as OpenSSH's `mac_compute` does, rather than as data.
class SSHUmac implements Mac {
  SSHUmac(this.macSize);

  @override
  final int macSize;

  Umac? _umac;
  final _input = BytesBuilder();

  @override
  String get algorithmName => 'UMAC-${macSize * 8}';

  @override
  void init(CipherParameters? params) {
    if (params is! KeyParameter) {
      throw ArgumentError.value(params, 'params', 'must be a KeyParameter');
    }
    _umac = Umac(params.key, macSize);
    reset();
  }

  @override
  void reset() => _input.clear();

  @override
  void updateByte(int inp) => _input.addByte(inp);

  @override
  void update(Uint8List inp, int inpOff, int len) =>
      _input.add(Uint8List.sublistView(inp, inpOff, inpOff + len));

  @override
  Uint8List process(Uint8List data) {
    update(data, 0, data.length);
    final out = Uint8List(macSize);
    doFinal(out, 0);
    return out;
  }

  @override
  int doFinal(Uint8List out, int outOff) {
    final umac = _umac;
    if (umac == null) throw StateError('SSHUmac used before init');
    final input = _input.takeBytes();
    if (input.length < 4) {
      throw StateError('SSHUmac needs the sequence number before the packet');
    }
    final nonce = Uint8List(8)..setRange(4, 8, input);
    final tag = umac.tag(Uint8List.sublistView(input, 4), nonce);
    out.setRange(outOff, outOff + macSize, tag);
    return macSize;
  }
}
