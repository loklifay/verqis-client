/// `dartssh2` reads every key type from the `openssh-key-v1` container, so
/// every converted format ends up in it.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

/// Running off the end is a [FormatException]: callers parse pasted files.
final class SshWireReader {
  SshWireReader(this._bytes);

  final Uint8List _bytes;
  int _offset = 0;

  bool get isDone => _offset >= _bytes.length;

  int readUint32() {
    _require(4);
    final value = ByteData.sublistView(
      _bytes,
      _offset,
      _offset + 4,
    ).getUint32(0);
    _offset += 4;
    return value;
  }

  Uint8List readString() {
    final length = readUint32();
    _require(length);
    final value = Uint8List.sublistView(_bytes, _offset, _offset + length);
    _offset += length;
    return value;
  }

  String readUtf8() => utf8.decode(readString(), allowMalformed: true);

  /// Unsigned: key material is never negative.
  BigInt readMpint() {
    var value = BigInt.zero;
    for (final byte in readString()) {
      value = (value << 8) | BigInt.from(byte);
    }
    return value;
  }

  void _require(int length) {
    if (length < 0 || _offset + length > _bytes.length) {
      throw const FormatException('A field runs past the end of the blob');
    }
  }
}

final class SshWireWriter {
  final BytesBuilder _buffer = BytesBuilder();

  void writeUint32(int value) {
    final field = ByteData(4)..setUint32(0, value);
    _buffer.add(field.buffer.asUint8List());
  }

  void writeString(List<int> value) {
    writeUint32(value.length);
    _buffer.add(value);
  }

  void writeUtf8(String value) => writeString(utf8.encode(value));

  /// A magnitude with the top bit set takes a leading zero, or it reads as
  /// negative.
  void writeMpint(BigInt value) {
    if (value <= BigInt.zero) {
      writeString(const <int>[]);
      return;
    }
    final bytes = <int>[];
    var remaining = value;
    while (remaining > BigInt.zero) {
      bytes.insert(0, (remaining & BigInt.from(0xff)).toInt());
      remaining >>= 8;
    }
    if (bytes.first & 0x80 != 0) bytes.insert(0, 0);
    writeString(bytes);
  }

  void writeBytes(List<int> value) => _buffer.add(value);

  Uint8List takeBytes() => _buffer.takeBytes();
}

const String _magic = 'openssh-key-v1\x00';

/// A constant, so one key always converts into the same bytes.
const int _checkValue = 0x616d6e7a;

/// `ssh-keygen` pads an unencrypted key to eight as well.
const int _paddingBlock = 8;

/// Unencrypted. Both blobs must open with the key type: the container does not
/// say what it carries.
String openSshPrivateKeyPem({
  required Uint8List publicBlob,
  required Uint8List privateBlob,
  String comment = '',
}) {
  final section = SshWireWriter()
    ..writeUint32(_checkValue)
    ..writeUint32(_checkValue)
    ..writeBytes(privateBlob)
    ..writeUtf8(comment);
  final body = section.takeBytes();

  final padded = SshWireWriter()..writeBytes(body);
  final missing = (_paddingBlock - body.length % _paddingBlock) % _paddingBlock;
  for (var index = 1; index <= missing; index++) {
    padded.writeBytes(<int>[index]);
  }

  final container = SshWireWriter()
    ..writeBytes(ascii.encode(_magic))
    ..writeUtf8('none')
    ..writeUtf8('none')
    ..writeString(const <int>[])
    ..writeUint32(1)
    ..writeString(publicBlob)
    ..writeString(padded.takeBytes());

  return pemDocument('OPENSSH PRIVATE KEY', container.takeBytes());
}

/// Seventy characters a line, as `ssh-keygen` writes.
String pemDocument(String label, List<int> der) {
  final encoded = base64.encode(der);
  final lines = <String>[
    for (var start = 0; start < encoded.length; start += 70)
      encoded.substring(start, min(start + 70, encoded.length)),
  ];
  return '-----BEGIN $label-----\n${lines.join('\n')}\n-----END $label-----\n';
}
