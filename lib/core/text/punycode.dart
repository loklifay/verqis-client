/// Punycode (RFC 3492) and IDNA labels (RFC 5890): only the ASCII form of a
/// name travels the wire.
library;

const int _base = 36;
const int _tmin = 1;
const int _tmax = 26;
const int _skew = 38;
const int _damp = 700;
const int _initialBias = 72;
const int _initialN = 0x80;
const int _delimiter = 0x2D;

const String _acePrefix = 'xn--';

/// Null for anything that is not a domain name, including an `xn--` label that
/// does not decode.
String? toAsciiDomain(String domain) {
  final trimmed = domain.trim();
  if (trimmed.isEmpty) return null;

  final labels = trimmed.split('.');
  final encoded = <String>[];
  for (final label in labels) {
    if (label.isEmpty) return null;
    final ascii = _toAsciiLabel(label);
    if (ascii == null || ascii.length > 63) return null;
    encoded.add(ascii);
  }
  final result = encoded.join('.');
  return result.length > 253 ? null : result;
}

/// A label that does not decode is left as it is.
String toUnicodeDomain(String domain) =>
    [for (final label in domain.split('.')) _toUnicodeLabel(label)].join('.');

/// Underscore is allowed: published names carry it (`_dmarc.example.com`).
final RegExp _labelShape = RegExp(r'^[a-z0-9_](?:[a-z0-9_-]*[a-z0-9_])?$');

final RegExp _labelCharacter = RegExp(r'^[a-z0-9_-]$');

String? _toAsciiLabel(String label) {
  final lower = label.toLowerCase();
  if (_isAscii(lower)) {
    if (!_labelShape.hasMatch(lower)) return null;
    return lower.startsWith(_acePrefix) && _decoded(lower) == null
        ? null
        : lower;
  }
  // Punycode encodes a space into an unresolvable A-label.
  for (final rune in lower.runes) {
    if (rune < 0x80 && !_labelCharacter.hasMatch(String.fromCharCode(rune))) {
      return null;
    }
  }
  final encoded = _encode(lower);
  return encoded == null ? null : '$_acePrefix$encoded';
}

String _toUnicodeLabel(String label) => _decoded(label.toLowerCase()) ?? label;

/// Refuses a label decoding to plain ASCII (`xn--nonsense-`), which IDNA
/// forbids.
String? _decoded(String label) {
  if (!label.startsWith(_acePrefix)) return null;
  final decoded = _decode(label.substring(4));
  if (decoded == null || decoded.isEmpty || _isAscii(decoded)) return null;
  return decoded;
}

bool _isAscii(String value) {
  for (final unit in value.codeUnits) {
    if (unit > 0x7F) return false;
  }
  return true;
}

int _adapt(int delta, int numPoints, bool firstTime) {
  var value = firstTime ? delta ~/ _damp : delta ~/ 2;
  value += value ~/ numPoints;
  var k = 0;
  while (value > ((_base - _tmin) * _tmax) ~/ 2) {
    value ~/= _base - _tmin;
    k += _base;
  }
  return k + ((_base - _tmin + 1) * value) ~/ (value + _skew);
}

String? _encode(String label) {
  final input = label.runes.toList();
  final output = StringBuffer();

  final basic = input.where((rune) => rune < _initialN).toList();
  for (final rune in basic) {
    output.writeCharCode(rune);
  }
  var handled = basic.length;
  if (handled > 0) output.writeCharCode(_delimiter);

  var n = _initialN;
  var delta = 0;
  var bias = _initialBias;

  while (handled < input.length) {
    var next = 0x10FFFF + 1;
    for (final rune in input) {
      if (rune >= n && rune < next) next = rune;
    }
    if (next - n > (0x7FFFFFFF - delta) ~/ (handled + 1)) return null;
    delta += (next - n) * (handled + 1);
    n = next;

    for (final rune in input) {
      if (rune < n) {
        delta++;
        if (delta == 0) return null;
        continue;
      }
      if (rune != n) continue;

      var q = delta;
      for (var k = _base; ; k += _base) {
        final t = k <= bias ? _tmin : (k >= bias + _tmax ? _tmax : k - bias);
        if (q < t) break;
        output.writeCharCode(_digitToCode(t + (q - t) % (_base - t)));
        q = (q - t) ~/ (_base - t);
      }
      output.writeCharCode(_digitToCode(q));
      bias = _adapt(delta, handled + 1, handled == basic.length);
      delta = 0;
      handled++;
    }
    delta++;
    n++;
  }
  return output.toString();
}

String? _decode(String encoded) {
  final delimiter = encoded.lastIndexOf('-');
  final basic = delimiter < 0 ? '' : encoded.substring(0, delimiter);
  if (!_isAscii(basic)) return null;

  final output = <int>[...basic.runes];
  var n = _initialN;
  var index = 0;
  var bias = _initialBias;

  var at = delimiter < 0 ? 0 : delimiter + 1;
  if (encoded.isEmpty) return null;

  while (at < encoded.length) {
    final previous = index;
    var weight = 1;
    for (var k = _base; ; k += _base) {
      if (at >= encoded.length) return null;
      final digit = _codeToDigit(encoded.codeUnitAt(at++));
      if (digit < 0) return null;
      if (digit > (0x7FFFFFFF - index) ~/ weight) return null;
      index += digit * weight;
      final t = k <= bias ? _tmin : (k >= bias + _tmax ? _tmax : k - bias);
      if (digit < t) break;
      if (weight > 0x7FFFFFFF ~/ (_base - t)) return null;
      weight *= _base - t;
    }
    bias = _adapt(index - previous, output.length + 1, previous == 0);
    if (index ~/ (output.length + 1) > 0x7FFFFFFF - n) return null;
    n += index ~/ (output.length + 1);
    index %= output.length + 1;
    if (n > 0x10FFFF) return null;
    output.insert(index, n);
    index++;
  }
  return String.fromCharCodes(output);
}

int _digitToCode(int digit) => digit + 22 + (digit < 26 ? 75 : 0);

int _codeToDigit(int code) {
  if (code >= 0x30 && code <= 0x39) return code - 0x30 + 26;
  if (code >= 0x41 && code <= 0x5A) return code - 0x41;
  if (code >= 0x61 && code <= 0x7A) return code - 0x61;
  return -1;
}
