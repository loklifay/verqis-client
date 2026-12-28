/// Each chunk is serialized as `QDataStream` writes it (big-endian,
/// `QByteArray` with a `uint32` length prefix) and then base64url encoded, as
/// in the original's `qrCodeUtils.cpp`.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

const int _magicCode = 1984;
const int _headerBytes = 8;

/// Finer than the original's 850 bytes: a code of 97 modules rather than 113,
/// so a weaker camera still reads it. Both readers accept any length.
const int _chunkBytes = 600;

/// The header counts the pieces in one byte.
const int _maxChunks = 255;

List<String> encodeQrChunks(List<int> payload) {
  if (payload.isEmpty) return const [];
  final chunkBytes = math.max(
    _chunkBytes,
    (payload.length / _maxChunks).ceil(),
  );
  final total = (payload.length / chunkBytes).ceil();
  return [
    for (var index = 0; index < total; index++)
      _encodeChunk(
        total: total,
        index: index,
        payload: payload.sublist(
          index * chunkBytes,
          math.min((index + 1) * chunkBytes, payload.length),
        ),
      ),
  ];
}

/// A code that is not a chunk, such as a single-QR `vpn://` link, leaves the
/// collector untouched: [add] returns null with [totalChunks] still zero.
final class QrChunkCollector {
  final Map<int, Uint8List> _chunks = {};

  int _totalChunks = 0;

  int get totalChunks => _totalChunks;

  int get receivedChunks => _chunks.length;

  bool get isEmpty => _chunks.isEmpty;

  bool holds(int index) => _chunks.containsKey(index);

  void reset() {
    _chunks.clear();
    _totalChunks = 0;
  }

  /// Null until the last missing chunk arrives.
  Uint8List? add(String code) {
    final chunk = _decodeChunk(code);
    if (chunk == null) return null;

    if (_totalChunks != chunk.total) {
      _chunks.clear();
      _totalChunks = chunk.total;
    }
    _chunks[chunk.index] = chunk.payload;
    if (_chunks.length != _totalChunks) return null;

    final assembled = BytesBuilder();
    for (var index = 0; index < _totalChunks; index++) {
      final part = _chunks[index];
      if (part == null) return null;
      assembled.add(part);
    }
    return assembled.toBytes();
  }
}

String _encodeChunk({
  required int total,
  required int index,
  required List<int> payload,
}) {
  final bytes = Uint8List(_headerBytes + payload.length);
  final view = ByteData.sublistView(bytes)
    ..setInt16(0, _magicCode)
    ..setUint8(2, total)
    ..setUint8(3, index)
    ..setUint32(4, payload.length);
  bytes.setRange(_headerBytes, bytes.length, payload);
  return base64Url.encode(view.buffer.asUint8List()).replaceAll('=', '');
}

({int total, int index, Uint8List payload})? _decodeChunk(String code) {
  final Uint8List bytes;
  try {
    bytes = base64.decode(base64.normalize(code.trim()));
  } on FormatException {
    return null;
  }
  if (bytes.length < _headerBytes) return null;

  final view = ByteData.sublistView(bytes);
  if (view.getInt16(0) != _magicCode) return null;

  final total = view.getUint8(2);
  final index = view.getUint8(3);
  final length = view.getUint32(4);
  if (total == 0 || index >= total) return null;
  if (bytes.length - _headerBytes != length) return null;

  return (total: total, index: index, payload: bytes.sublist(_headerBytes));
}

/// What codes read together, such as off a few pictures, amount to.
sealed class QrReading {
  const QrReading();
}

final class QrAssembled extends QrReading {
  const QrAssembled(this.payload);

  final Uint8List payload;
}

/// A code that is not a chunk, met before any chunk was.
final class QrPlain extends QrReading {
  const QrPlain(this.text);

  final String text;
}

final class QrIncomplete extends QrReading {
  const QrIncomplete({required this.received, required this.total});

  final int received;
  final int total;
}

final class QrNone extends QrReading {
  const QrNone();
}

QrReading resolveQrCodes(Iterable<String> codes) {
  final collector = QrChunkCollector();
  for (final code in codes) {
    final Uint8List? assembled = collector.add(code);
    if (assembled != null) return QrAssembled(assembled);
    if (collector.isEmpty) return QrPlain(code);
  }
  return collector.isEmpty
      ? const QrNone()
      : QrIncomplete(
          received: collector.receivedChunks,
          total: collector.totalChunks,
        );
}
