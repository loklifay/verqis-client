import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// Streamlined NTRU Prime sntrup761, ported from the public-domain
/// supercop-20240808 `crypto_kem/sntrup761/compact` that OpenSSH carries in
/// `sntrup761.c`. Names follow that file so the two can be read side by side.
class Sntrup761 {
  static const publicKeyLength = 1158;
  static const secretKeyLength = 1763;
  static const ciphertextLength = 1039;
  static const sharedSecretLength = 32;

  /// `crypto_kem_sntrup761_keypair`. [random] stands in for `randombytes`
  /// and is called in the same order and with the same lengths.
  static (Uint8List, Uint8List) generateKeyPair(
    Uint8List Function(int length) random,
  ) {
    final pk = Uint8List(publicKeyLength);
    final sk = Uint8List(secretKeyLength);
    _zKeyGen(pk, sk, random);
    var offset = _secretKeysBytes;
    sk.setRange(offset, offset + publicKeyLength, pk);
    offset += publicKeyLength;
    sk.setRange(offset, offset + _smallBytes, random(_smallBytes));
    offset += _smallBytes;
    sk.setRange(offset, offset + _hashBytes, _hashPrefix(4, pk));
    return (pk, sk);
  }

  /// `crypto_kem_sntrup761_enc`: returns the shared secret and the
  /// ciphertext.
  static (Uint8List, Uint8List) encapsulate(
    Uint8List pk,
    Uint8List Function(int length) random,
  ) {
    _checkLength(pk, publicKeyLength, 'pk');
    final cache = _hashPrefix(4, pk);
    final r = _shortRandom(random);
    final c = Uint8List(ciphertextLength);
    final rEnc = _hide(c, r, pk, cache);
    return (_hashSession(1, rEnc, c), c);
  }

  /// `crypto_kem_sntrup761_dec`. A ciphertext that does not re-encrypt to
  /// itself yields the session key of the stored random [rho] instead.
  static Uint8List decapsulate(Uint8List sk, Uint8List c) {
    _checkLength(sk, secretKeyLength, 'sk');
    _checkLength(c, ciphertextLength, 'c');
    final pk = Uint8List.sublistView(
      sk,
      _secretKeysBytes,
      _secretKeysBytes + publicKeyLength,
    );
    final rhoOffset = _secretKeysBytes + publicKeyLength;
    final rho = Uint8List.sublistView(sk, rhoOffset, rhoOffset + _smallBytes);
    final cache = Uint8List.sublistView(sk, rhoOffset + _smallBytes);

    final r = _zDecrypt(c, sk);
    final cnew = Uint8List(ciphertextLength);
    final rEnc = _hide(cnew, r, pk, cache);
    var differentBits = 0;
    for (var i = 0; i < ciphertextLength; i++) {
      differentBits |= c[i] ^ cnew[i];
    }
    final mask = (((differentBits - 1) >> 8) & 1) - 1;
    for (var i = 0; i < _smallBytes; i++) {
      rEnc[i] ^= mask & (rEnc[i] ^ rho[i]);
    }
    return _hashSession(1 + mask, rEnc, c);
  }
}

const _p = 761;
const _q = 4591;
const _w = 286;
const _q12 = (_q - 1) ~/ 2;
const _hashBytes = 32;
const _smallBytes = (_p + 3) ~/ 4;
const _secretKeysBytes = 2 * _smallBytes;
const _confirmBytes = 32;
const _roundedBytes = Sntrup761.ciphertextLength - _confirmBytes;

void _checkLength(Uint8List bytes, int length, String name) {
  if (bytes.length != length) {
    throw ArgumentError.value(bytes.length, name, 'must be $length bytes');
  }
}

int _f3Freeze(int x) => x - 3 * ((10923 * x + 16384) >> 15);

int _fqFreeze(int x) {
  const q16 = (0x10000 + _q ~/ 2) ~/ _q;
  const q20 = (0x100000 + _q ~/ 2) ~/ _q;
  const q28 = (0x10000000 + _q ~/ 2) ~/ _q;
  x -= _q * ((q16 * x) >> 16);
  x -= _q * ((q20 * x) >> 20);
  return x - _q * ((q28 * x + 0x8000000) >> 28);
}

int _nonzeroMask(int x) => x == 0 ? 0 : -1;

int _negativeMask(int x) => x < 0 ? -1 : 0;

int _weightwMask(Int8List r) {
  var weight = 0;
  for (var i = 0; i < _p; i++) {
    weight += r[i] & 1;
  }
  return _nonzeroMask(weight - _w);
}

void _encode(Uint8List out, int offset, List<int> r, List<int> m) {
  var position = offset;
  var length = r.length;
  var values = r;
  var moduli = m;
  while (length > 1) {
    final half = (length + 1) ~/ 2;
    final r2 = List<int>.filled(half, 0);
    final m2 = List<int>.filled(half, 0);
    var i = 0;
    for (; i < length - 1; i += 2) {
      final m0 = moduli[i];
      var value = values[i] + values[i + 1] * m0;
      var modulus = moduli[i + 1] * m0;
      while (modulus >= 16384) {
        out[position++] = value & 0xff;
        value >>= 8;
        modulus = (modulus + 255) >> 8;
      }
      r2[i ~/ 2] = value;
      m2[i ~/ 2] = modulus;
    }
    if (i < length) {
      r2[i ~/ 2] = values[i];
      m2[i ~/ 2] = moduli[i];
    }
    values = r2;
    moduli = m2;
    length = half;
  }
  var value = values[0];
  var modulus = moduli[0];
  while (modulus > 1) {
    out[position++] = value & 0xff;
    value >>= 8;
    modulus = (modulus + 255) >> 8;
  }
}

List<int> _decode(Uint8List s, int offset, List<int> m) {
  final length = m.length;
  if (length == 1) {
    if (m[0] == 1) return [0];
    if (m[0] <= 256) return [s[offset] % m[0]];
    return [(s[offset] + (s[offset + 1] << 8)) % m[0]];
  }
  final half = (length + 1) ~/ 2;
  final m2 = List<int>.filled(half, 0);
  final bottomR = List<int>.filled(length ~/ 2, 0);
  final bottomT = List<int>.filled(length ~/ 2, 0);
  var position = offset;
  var i = 0;
  for (; i < length - 1; i += 2) {
    final modulus = m[i] * m[i + 1];
    if (modulus > 256 * 16383) {
      bottomT[i ~/ 2] = 256 * 256;
      bottomR[i ~/ 2] = s[position] + 256 * s[position + 1];
      position += 2;
      m2[i ~/ 2] = (((modulus + 255) >> 8) + 255) >> 8;
    } else if (modulus >= 16384) {
      bottomT[i ~/ 2] = 256;
      bottomR[i ~/ 2] = s[position];
      position += 1;
      m2[i ~/ 2] = (modulus + 255) >> 8;
    } else {
      bottomT[i ~/ 2] = 1;
      bottomR[i ~/ 2] = 0;
      m2[i ~/ 2] = modulus;
    }
  }
  if (i < length) m2[i ~/ 2] = m[i];
  final r2 = _decode(s, position, m2);
  final out = <int>[];
  for (i = 0; i < length - 1; i += 2) {
    final value = bottomR[i ~/ 2] + bottomT[i ~/ 2] * r2[i ~/ 2];
    out
      ..add(value % m[i])
      ..add((value ~/ m[i]) % m[i + 1]);
  }
  if (i < length) out.add(r2[i ~/ 2]);
  return out;
}

Int8List _r3FromRq(Int16List r) {
  final out = Int8List(_p);
  for (var i = 0; i < _p; i++) {
    out[i] = _f3Freeze(r[i]);
  }
  return out;
}

Int8List _r3Mult(Int8List f, Int8List g) {
  final fg = Int32List(_p + _p - 1);
  for (var i = 0; i < _p; i++) {
    for (var j = 0; j < _p; j++) {
      fg[i + j] += f[i] * g[j];
    }
  }
  for (var i = _p; i < _p + _p - 1; i++) {
    fg[i - _p] += fg[i];
  }
  for (var i = _p; i < _p + _p - 1; i++) {
    fg[i - _p + 1] += fg[i];
  }
  final h = Int8List(_p);
  for (var i = 0; i < _p; i++) {
    h[i] = _f3Freeze(fg[i]);
  }
  return h;
}

/// Returns 0 when [input] is invertible in R3, and the inverse in [out].
int _r3Recip(Int8List out, Int8List input) {
  final f = Int32List(_p + 1);
  final g = Int32List(_p + 1);
  final v = Int32List(_p + 1);
  final r = Int32List(_p + 1);
  var delta = 1;
  r[0] = 1;
  f[0] = 1;
  f[_p - 1] = f[_p] = -1;
  for (var i = 0; i < _p; i++) {
    g[_p - 1 - i] = input[i];
  }
  for (var loop = 0; loop < 2 * _p - 1; loop++) {
    for (var i = _p; i > 0; i--) {
      v[i] = v[i - 1];
    }
    v[0] = 0;
    final sign = -g[0] * f[0];
    final swap = _negativeMask(-delta) & _nonzeroMask(g[0]);
    delta ^= swap & (delta ^ -delta);
    delta += 1;
    for (var i = 0; i < _p + 1; i++) {
      var t = swap & (f[i] ^ g[i]);
      f[i] ^= t;
      g[i] ^= t;
      t = swap & (v[i] ^ r[i]);
      v[i] ^= t;
      r[i] ^= t;
    }
    for (var i = 0; i < _p + 1; i++) {
      g[i] = _f3Freeze(g[i] + sign * f[i]);
    }
    for (var i = 0; i < _p + 1; i++) {
      r[i] = _f3Freeze(r[i] + sign * v[i]);
    }
    for (var i = 0; i < _p; i++) {
      g[i] = g[i + 1];
    }
    g[_p] = 0;
  }
  final sign = f[0];
  for (var i = 0; i < _p; i++) {
    out[i] = sign * v[_p - 1 - i];
  }
  return _nonzeroMask(delta);
}

Int16List _rqMultSmall(Int16List f, Int8List g) {
  final fg = Int32List(_p + _p - 1);
  for (var i = 0; i < _p; i++) {
    final fi = f[i];
    for (var j = 0; j < _p; j++) {
      fg[i + j] += fi * g[j];
    }
  }
  for (var i = _p; i < _p + _p - 1; i++) {
    fg[i - _p] += fg[i];
  }
  for (var i = _p; i < _p + _p - 1; i++) {
    fg[i - _p + 1] += fg[i];
  }
  final h = Int16List(_p);
  for (var i = 0; i < _p; i++) {
    h[i] = _fqFreeze(fg[i]);
  }
  return h;
}

int _fqRecip(int a1) {
  var i = 1;
  var ai = a1;
  while (i < _q - 2) {
    ai = _fqFreeze(a1 * ai);
    i += 1;
  }
  return ai;
}

Int16List _rqRecip3(Int8List input) {
  final f = Int32List(_p + 1);
  final g = Int32List(_p + 1);
  final v = Int32List(_p + 1);
  final r = Int32List(_p + 1);
  var delta = 1;
  r[0] = _fqRecip(3);
  f[0] = 1;
  f[_p - 1] = f[_p] = -1;
  for (var i = 0; i < _p; i++) {
    g[_p - 1 - i] = input[i];
  }
  for (var loop = 0; loop < 2 * _p - 1; loop++) {
    for (var i = _p; i > 0; i--) {
      v[i] = v[i - 1];
    }
    v[0] = 0;
    final swap = _negativeMask(-delta) & _nonzeroMask(g[0]);
    delta ^= swap & (delta ^ -delta);
    delta += 1;
    for (var i = 0; i < _p + 1; i++) {
      var t = swap & (f[i] ^ g[i]);
      f[i] ^= t;
      g[i] ^= t;
      t = swap & (v[i] ^ r[i]);
      v[i] ^= t;
      r[i] ^= t;
    }
    final f0 = f[0];
    final g0 = g[0];
    for (var i = 0; i < _p + 1; i++) {
      g[i] = _fqFreeze(f0 * g[i] - g0 * f[i]);
    }
    for (var i = 0; i < _p + 1; i++) {
      r[i] = _fqFreeze(f0 * r[i] - g0 * v[i]);
    }
    for (var i = 0; i < _p; i++) {
      g[i] = g[i + 1];
    }
    g[_p] = 0;
  }
  final scale = _fqRecip(f[0]);
  final out = Int16List(_p);
  for (var i = 0; i < _p; i++) {
    out[i] = _fqFreeze(scale * v[_p - 1 - i]);
  }
  return out;
}

Int16List _round(Int16List a) {
  final out = Int16List(_p);
  for (var i = 0; i < _p; i++) {
    out[i] = a[i] - _f3Freeze(a[i]);
  }
  return out;
}

/// djbsort `crypto_sort/int32/portable4`, applied to unsigned values as
/// `crypto_sort_uint32` does: a fixed comparator network, so the order of the
/// secret list does not steer the branches.
void _sortUint32(Uint32List x) {
  final n = x.length;
  if (n < 2) return;
  void minmax(int i, int j) {
    final a = x[i];
    final b = x[j];
    final swap = (b - a) >> 63;
    x[i] = a ^ (swap & (a ^ b));
    x[j] = b ^ (swap & (a ^ b));
  }

  var top = 1;
  while (top < n - top) {
    top += top;
  }
  for (var p = top; p >= 1; p >>= 1) {
    var i = 0;
    while (i + 2 * p <= n) {
      for (var j = i; j < i + p; j++) {
        minmax(j, j + p);
      }
      i += 2 * p;
    }
    for (var j = i; j < n - p; j++) {
      minmax(j, j + p);
    }

    i = 0;
    var j = 0;
    for (var q = top; q > p; q >>= 1) {
      var done = false;
      if (j != i) {
        for (;;) {
          if (j == n - q) {
            done = true;
            break;
          }
          var a = x[j + p];
          for (var r = q; r > p; r >>= 1) {
            final b = x[j + r];
            final swap = (b - a) >> 63;
            x[j + r] = b ^ (swap & (a ^ b));
            a ^= swap & (a ^ b);
          }
          x[j + p] = a;
          j++;
          if (j == i + p) {
            i += 2 * p;
            break;
          }
        }
      }
      if (done) continue;
      while (i + p <= n - q) {
        for (j = i; j < i + p; j++) {
          var a = x[j + p];
          for (var r = q; r > p; r >>= 1) {
            final b = x[j + r];
            final swap = (b - a) >> 63;
            x[j + r] = b ^ (swap & (a ^ b));
            a ^= swap & (a ^ b);
          }
          x[j + p] = a;
        }
        i += 2 * p;
      }
      j = i;
      while (j < n - q) {
        var a = x[j + p];
        for (var r = q; r > p; r >>= 1) {
          final b = x[j + r];
          final swap = (b - a) >> 63;
          x[j + r] = b ^ (swap & (a ^ b));
          a ^= swap & (a ^ b);
        }
        x[j + p] = a;
        j++;
      }
    }
  }
}

Int8List _shortFromList(Uint32List input) {
  final l = Uint32List(_p);
  for (var i = 0; i < _w; i++) {
    l[i] = input[i] & 0xfffffffe;
  }
  for (var i = _w; i < _p; i++) {
    l[i] = (input[i] & 0xfffffffd) | 1;
  }
  _sortUint32(l);
  final out = Int8List(_p);
  for (var i = 0; i < _p; i++) {
    out[i] = (l[i] & 3) - 1;
  }
  return out;
}

Uint8List _hashPrefix(int b, Uint8List input) {
  final digest = SHA512Digest()..updateByte(b);
  digest.update(input, 0, input.length);
  final h = Uint8List(64);
  digest.doFinal(h, 0);
  return Uint8List.fromList(h.sublist(0, 32));
}

Uint32List _urandom32List(Uint8List Function(int length) random) {
  final out = Uint32List(_p);
  for (var i = 0; i < _p; i++) {
    final c = random(4);
    out[i] = c[0] | (c[1] << 8) | (c[2] << 16) | (c[3] << 24);
  }
  return out;
}

Int8List _shortRandom(Uint8List Function(int length) random) =>
    _shortFromList(_urandom32List(random));

Int8List _smallRandom(Uint8List Function(int length) random) {
  final l = _urandom32List(random);
  final out = Int8List(_p);
  for (var i = 0; i < _p; i++) {
    out[i] = (((l[i] & 0x3fffffff) * 3) >> 30) - 1;
  }
  return out;
}

void _zKeyGen(Uint8List pk, Uint8List sk, Uint8List Function(int) random) {
  final ginv = Int8List(_p);
  Int8List g;
  do {
    g = _smallRandom(random);
  } while (_r3Recip(ginv, g) != 0);
  final f = _shortRandom(random);
  final h = _rqMultSmall(_rqRecip3(f), g);
  _rqEncode(pk, h);
  _smallEncode(sk, 0, f);
  _smallEncode(sk, _smallBytes, ginv);
}

void _smallEncode(Uint8List s, int offset, Int8List f) {
  var position = offset;
  var index = 0;
  for (var i = 0; i < _p ~/ 4; i++) {
    var x = 0;
    for (var j = 0; j < 4; j++) {
      x += (f[index++] + 1) << (2 * j);
    }
    s[position++] = x;
  }
  s[position] = f[index] + 1;
}

Int8List _smallDecode(Uint8List s, int offset) {
  final f = Int8List(_p);
  var index = 0;
  var position = offset;
  for (var i = 0; i < _p ~/ 4; i++) {
    final x = s[position++];
    for (var j = 0; j < 4; j++) {
      f[index++] = ((x >> (2 * j)) & 3) - 1;
    }
  }
  f[index] = (s[position] & 3) - 1;
  return f;
}

void _rqEncode(Uint8List s, Int16List r) {
  _encode(s, 0, [for (final x in r) x + _q12], List<int>.filled(_p, _q));
}

Int16List _rqDecode(Uint8List s) {
  final r = _decode(s, 0, List<int>.filled(_p, _q));
  return Int16List.fromList([for (final x in r) x - _q12]);
}

void _roundedEncode(Uint8List s, Int16List r) {
  _encode(
    s,
    0,
    [for (final x in r) ((x + _q12) * 10923) >> 15],
    List<int>.filled(_p, (_q + 2) ~/ 3),
  );
}

Int16List _roundedDecode(Uint8List s) {
  final r = _decode(s, 0, List<int>.filled(_p, (_q + 2) ~/ 3));
  return Int16List.fromList([for (final x in r) x * 3 - _q12]);
}

Int8List _zDecrypt(Uint8List c, Uint8List sk) {
  final f = _smallDecode(sk, 0);
  final v = _smallDecode(sk, _smallBytes);
  final cq = _roundedDecode(Uint8List.sublistView(c, 0, _roundedBytes));
  final cf = _rqMultSmall(cq, f);
  final cf3 = Int16List(_p);
  for (var i = 0; i < _p; i++) {
    cf3[i] = _fqFreeze(3 * cf[i]);
  }
  final ev = _r3Mult(_r3FromRq(cf3), v);
  final mask = _weightwMask(ev);
  final r = Int8List(_p);
  for (var i = 0; i < _w; i++) {
    r[i] = ((ev[i] ^ 1) & ~mask) ^ 1;
  }
  for (var i = _w; i < _p; i++) {
    r[i] = ev[i] & ~mask;
  }
  return r;
}

/// Writes the ciphertext of [r] into [c] and returns the encoding of [r].
Uint8List _hide(Uint8List c, Int8List r, Uint8List pk, Uint8List cache) {
  final rEnc = Uint8List(_smallBytes);
  _smallEncode(rEnc, 0, r);
  final h = _rqDecode(pk);
  _roundedEncode(c, _round(_rqMultSmall(h, r)));
  final confirm = _hashPrefix(
    2,
    Uint8List.fromList([..._hashPrefix(3, rEnc), ...cache]),
  );
  c.setRange(_roundedBytes, Sntrup761.ciphertextLength, confirm);
  return rEnc;
}

Uint8List _hashSession(int b, Uint8List y, Uint8List z) =>
    _hashPrefix(b, Uint8List.fromList([..._hashPrefix(3, y), ...z]));
