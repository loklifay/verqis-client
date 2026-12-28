import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// ML-KEM-768 as specified in FIPS 203: key generation and decapsulation for
/// the client of `mlkem768x25519-sha256`, and encapsulation, which
/// decapsulation runs again for its implicit rejection.
class MLKem768 {
  static const publicKeyLength = 1184;
  static const secretKeyLength = 2400;
  static const ciphertextLength = 1088;
  static const sharedSecretLength = 32;

  /// FIPS 203 Algorithm 16, ML-KEM.KeyGen_internal: [d] and [z] are 32 random
  /// bytes each. Returns the encapsulation and decapsulation keys.
  static (Uint8List, Uint8List) generateKeyPair(Uint8List d, Uint8List z) {
    _checkLength(d, 32, 'd');
    _checkLength(z, 32, 'z');
    final (ek, dkPke) = _pkeKeyGen(d);
    final dk = BytesBuilder(copy: false)
      ..add(dkPke)
      ..add(ek)
      ..add(_sha3(256, [ek]))
      ..add(z);
    return (ek, dk.takeBytes());
  }

  /// FIPS 203 Algorithm 17, ML-KEM.Encaps_internal with the 32-byte [m].
  /// Returns the shared secret and the ciphertext.
  static (Uint8List, Uint8List) encapsulate(Uint8List ek, Uint8List m) {
    _checkLength(ek, publicKeyLength, 'ek');
    _checkLength(m, 32, 'm');
    final kr = _sha3(512, [
      m,
      _sha3(256, [ek])
    ]);
    final c = _pkeEncrypt(ek, m, Uint8List.sublistView(kr, 32));
    return (Uint8List.fromList(kr.sublist(0, 32)), c);
  }

  /// FIPS 203 Algorithm 18, ML-KEM.Decaps_internal. A ciphertext that does
  /// not re-encrypt to itself yields the pseudorandom rejection key.
  static Uint8List decapsulate(Uint8List dk, Uint8List c) {
    _checkLength(dk, secretKeyLength, 'dk');
    _checkLength(c, ciphertextLength, 'c');
    const pkeLength = 384 * _k;
    final dkPke = Uint8List.sublistView(dk, 0, pkeLength);
    final ek =
        Uint8List.sublistView(dk, pkeLength, pkeLength + publicKeyLength);
    final h = Uint8List.sublistView(
      dk,
      pkeLength + publicKeyLength,
      pkeLength + publicKeyLength + 32,
    );
    final z = Uint8List.sublistView(dk, pkeLength + publicKeyLength + 32);

    final m = _pkeDecrypt(dkPke, c);
    final kr = _sha3(512, [m, h]);
    final rejected = _shake(256, [z, c], 32);
    final reencrypted = _pkeEncrypt(ek, m, Uint8List.sublistView(kr, 32));

    var diff = 0;
    for (var i = 0; i < c.length; i++) {
      diff |= c[i] ^ reencrypted[i];
    }
    final keep = ((diff - 1) >> 8) & 0xff;
    final key = Uint8List(32);
    for (var i = 0; i < 32; i++) {
      key[i] = (kr[i] & keep) | (rejected[i] & ~keep & 0xff);
    }
    return key;
  }
}

const _n = 256;
const _q = 3329;
const _k = 3;
const _eta1 = 2;
const _eta2 = 2;
const _du = 10;
const _dv = 4;

/// 17^BitRev7(i) mod q, for i in 0..127.
final Int32List _zetas = () {
  final zetas = Int32List(128);
  for (var i = 0; i < 128; i++) {
    zetas[i] = _power(17, _bitRev7(i));
  }
  return zetas;
}();

/// 17^(2·BitRev7(i)+1) mod q, the moduli of the base case products.
final Int32List _gammas = () {
  final gammas = Int32List(128);
  for (var i = 0; i < 128; i++) {
    gammas[i] = _power(17, 2 * _bitRev7(i) + 1);
  }
  return gammas;
}();

int _bitRev7(int value) {
  var result = 0;
  for (var bit = 0; bit < 7; bit++) {
    result |= ((value >> bit) & 1) << (6 - bit);
  }
  return result;
}

int _power(int base, int exponent) {
  var result = 1;
  for (var i = 0; i < exponent; i++) {
    result = result * base % _q;
  }
  return result;
}

void _checkLength(Uint8List bytes, int length, String name) {
  if (bytes.length != length) {
    throw ArgumentError.value(bytes.length, name, 'must be $length bytes');
  }
}

Uint8List _sha3(int bits, List<Uint8List> parts) {
  final digest = SHA3Digest(bits);
  for (final part in parts) {
    digest.update(part, 0, part.length);
  }
  final out = Uint8List(digest.digestSize);
  digest.doFinal(out, 0);
  return out;
}

Uint8List _shake(int bits, List<Uint8List> parts, int length) {
  final digest = SHAKEDigest(bits);
  for (final part in parts) {
    digest.update(part, 0, part.length);
  }
  final out = Uint8List(length);
  digest.doOutput(out, 0, length);
  return out;
}

/// Algorithm 7, SampleNTT: rejection sampling from SHAKE128(rho‖j‖i).
Int32List _sampleNtt(Uint8List rho, int j, int i) {
  final xof = SHAKEDigest(128);
  xof.update(rho, 0, rho.length);
  xof.update(Uint8List.fromList([j, i]), 0, 2);
  final a = Int32List(_n);
  final block = Uint8List(168);
  var count = 0;
  while (count < _n) {
    xof.doOutput(block, 0, block.length);
    for (var offset = 0;
        offset + 3 <= block.length && count < _n;
        offset += 3) {
      final d1 = block[offset] | ((block[offset + 1] & 0x0f) << 8);
      final d2 = (block[offset + 1] >> 4) | (block[offset + 2] << 4);
      if (d1 < _q) a[count++] = d1;
      if (d2 < _q && count < _n) a[count++] = d2;
    }
  }
  return a;
}

/// Algorithm 8, SamplePolyCBD_eta over PRF_eta(s, b) = SHAKE256(s‖b).
Int32List _samplePolyCbd(int eta, Uint8List seed, int nonce) {
  final bytes = _shake(
      256,
      [
        seed,
        Uint8List.fromList([nonce]),
      ],
      64 * eta);
  final f = Int32List(_n);
  int bit(int index) => (bytes[index >> 3] >> (index & 7)) & 1;
  for (var i = 0; i < _n; i++) {
    var x = 0;
    var y = 0;
    for (var j = 0; j < eta; j++) {
      x += bit(2 * i * eta + j);
      y += bit(2 * i * eta + eta + j);
    }
    f[i] = (x - y) % _q;
  }
  return f;
}

/// Algorithm 9, NTT, in place.
void _ntt(Int32List f) {
  var i = 1;
  for (var len = 128; len >= 2; len >>= 1) {
    for (var start = 0; start < _n; start += 2 * len) {
      final zeta = _zetas[i++];
      for (var j = start; j < start + len; j++) {
        final t = zeta * f[j + len] % _q;
        f[j + len] = (f[j] - t) % _q;
        f[j] = (f[j] + t) % _q;
      }
    }
  }
}

/// Algorithm 10, NTT^-1, in place.
void _inverseNtt(Int32List f) {
  var i = 127;
  for (var len = 2; len <= 128; len <<= 1) {
    for (var start = 0; start < _n; start += 2 * len) {
      final zeta = _zetas[i--];
      for (var j = start; j < start + len; j++) {
        final t = f[j];
        f[j] = (t + f[j + len]) % _q;
        f[j + len] = zeta * (f[j + len] - t) % _q;
      }
    }
  }
  for (var j = 0; j < _n; j++) {
    f[j] = f[j] * 3303 % _q;
  }
}

/// Algorithms 11 and 12: adds the NTT-domain product [f]·[g] into [h].
void _multiplyNttsInto(Int32List h, Int32List f, Int32List g) {
  for (var i = 0; i < 128; i++) {
    final a0 = f[2 * i];
    final a1 = f[2 * i + 1];
    final b0 = g[2 * i];
    final b1 = g[2 * i + 1];
    h[2 * i] = (h[2 * i] + a0 * b0 + a1 * b1 % _q * _gammas[i]) % _q;
    h[2 * i + 1] = (h[2 * i + 1] + a0 * b1 + a1 * b0) % _q;
  }
}

int _compress(int x, int d) => (((x << d) + (_q >> 1)) ~/ _q) & ((1 << d) - 1);

int _decompress(int y, int d) => (y * _q + (1 << (d - 1))) >> d;

/// Algorithm 5, ByteEncode_d.
void _byteEncode(int d, Int32List f, Uint8List out, int offset) {
  var buffer = 0;
  var bits = 0;
  var position = offset;
  for (var i = 0; i < _n; i++) {
    buffer |= f[i] << bits;
    bits += d;
    while (bits >= 8) {
      out[position++] = buffer & 0xff;
      buffer >>= 8;
      bits -= 8;
    }
  }
}

/// Algorithm 6, ByteDecode_d.
Int32List _byteDecode(int d, Uint8List bytes, int offset) {
  final f = Int32List(_n);
  final mask = (1 << d) - 1;
  var buffer = 0;
  var bits = 0;
  var position = offset;
  for (var i = 0; i < _n; i++) {
    while (bits < d) {
      buffer |= bytes[position++] << bits;
      bits += 8;
    }
    f[i] = buffer & mask;
    buffer >>= d;
    bits -= d;
  }
  if (d == 12) {
    for (var i = 0; i < _n; i++) {
      f[i] %= _q;
    }
  }
  return f;
}

List<List<Int32List>> _matrix(Uint8List rho) => [
      for (var i = 0; i < _k; i++)
        [for (var j = 0; j < _k; j++) _sampleNtt(rho, j, i)],
    ];

/// Algorithm 13, K-PKE.KeyGen.
(Uint8List, Uint8List) _pkeKeyGen(Uint8List d) {
  final seeds = _sha3(512, [
    d,
    Uint8List.fromList([_k]),
  ]);
  final rho = Uint8List.fromList(seeds.sublist(0, 32));
  final sigma = Uint8List.sublistView(seeds, 32);
  final a = _matrix(rho);

  var nonce = 0;
  final s = [
    for (var i = 0; i < _k; i++) _samplePolyCbd(_eta1, sigma, nonce++)
  ];
  final e = [
    for (var i = 0; i < _k; i++) _samplePolyCbd(_eta1, sigma, nonce++)
  ];
  s.forEach(_ntt);
  e.forEach(_ntt);

  final ek = Uint8List(384 * _k + 32);
  final dk = Uint8List(384 * _k);
  for (var i = 0; i < _k; i++) {
    final t = Int32List.fromList(e[i]);
    for (var j = 0; j < _k; j++) {
      _multiplyNttsInto(t, a[i][j], s[j]);
    }
    _byteEncode(12, t, ek, 384 * i);
    _byteEncode(12, s[i], dk, 384 * i);
  }
  ek.setRange(384 * _k, ek.length, rho);
  return (ek, dk);
}

/// Algorithm 14, K-PKE.Encrypt.
Uint8List _pkeEncrypt(Uint8List ek, Uint8List m, Uint8List r) {
  final t = [for (var i = 0; i < _k; i++) _byteDecode(12, ek, 384 * i)];
  final rho = Uint8List.sublistView(ek, 384 * _k);
  final a = _matrix(rho);

  var nonce = 0;
  final y = [for (var i = 0; i < _k; i++) _samplePolyCbd(_eta1, r, nonce++)];
  final e1 = [for (var i = 0; i < _k; i++) _samplePolyCbd(_eta2, r, nonce++)];
  final e2 = _samplePolyCbd(_eta2, r, nonce);
  y.forEach(_ntt);

  final c = Uint8List(32 * (_du * _k + _dv));
  for (var i = 0; i < _k; i++) {
    final u = Int32List(_n);
    for (var j = 0; j < _k; j++) {
      _multiplyNttsInto(u, a[j][i], y[j]);
    }
    _inverseNtt(u);
    for (var x = 0; x < _n; x++) {
      u[x] = _compress((u[x] + e1[i][x]) % _q, _du);
    }
    _byteEncode(_du, u, c, 32 * _du * i);
  }

  final v = Int32List(_n);
  for (var i = 0; i < _k; i++) {
    _multiplyNttsInto(v, t[i], y[i]);
  }
  _inverseNtt(v);
  final mu = _byteDecode(1, m, 0);
  for (var x = 0; x < _n; x++) {
    v[x] = _compress((v[x] + e2[x] + _decompress(mu[x], 1)) % _q, _dv);
  }
  _byteEncode(_dv, v, c, 32 * _du * _k);
  return c;
}

/// Algorithm 15, K-PKE.Decrypt.
Uint8List _pkeDecrypt(Uint8List dkPke, Uint8List c) {
  final w = Int32List(_n);
  for (var i = 0; i < _k; i++) {
    final u = _byteDecode(_du, c, 32 * _du * i);
    for (var x = 0; x < _n; x++) {
      u[x] = _decompress(u[x], _du);
    }
    _ntt(u);
    _multiplyNttsInto(w, _byteDecode(12, dkPke, 384 * i), u);
  }
  _inverseNtt(w);
  final v = _byteDecode(_dv, c, 32 * _du * _k);
  for (var x = 0; x < _n; x++) {
    w[x] = _compress((_decompress(v[x], _dv) - w[x]) % _q, 1);
  }
  final m = Uint8List(32);
  _byteEncode(1, w, m, 0);
  return m;
}
