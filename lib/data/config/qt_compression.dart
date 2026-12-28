/// Qt's `qCompress`: a big-endian `uint32` uncompressed size followed by an
/// RFC 1950 stream. Without the header the original client rejects our links.
library;

import 'dart:io';
import 'dart:typed_data';

const int _headerBytes = 4;
const int _compressionLevel = 8;

Uint8List qCompress(List<int> data) {
  final header = ByteData(_headerBytes)..setUint32(0, data.length);
  final deflated = ZLibCodec(level: _compressionLevel).encode(data);
  return Uint8List(_headerBytes + deflated.length)
    ..setRange(0, _headerBytes, header.buffer.asUint8List())
    ..setRange(_headerBytes, _headerBytes + deflated.length, deflated);
}

/// Far above any config, and far below what a link of a few kilobytes can
/// inflate to: a link arrives from a browser or another process.
const int _uncompressLimit = 16 << 20;

/// Null when [data] is not a `qCompress` payload or would inflate past [limit].
/// The header is only a size hint, as Qt reads it: the Amnezia app writes
/// `00 00 00 ff` in front of a subscription key whatever it inflates to.
Uint8List? qUncompress(List<int> data, {int limit = _uncompressLimit}) {
  if (data.length <= _headerBytes) return null;
  final bytes = data is Uint8List ? data : Uint8List.fromList(data);
  if (ByteData.sublistView(bytes).getUint32(0) > limit) return null;
  final inflated = BytesBuilder(copy: false);
  final sink = ZLibDecoder().startChunkedConversion(
    _BoundedSink(inflated, limit),
  );
  try {
    for (var at = _headerBytes; at < bytes.length; at += _chunkBytes) {
      final end = at + _chunkBytes < bytes.length
          ? at + _chunkBytes
          : bytes.length;
      sink.add(Uint8List.sublistView(bytes, at, end));
    }
    sink.close();
  } on FormatException {
    return null;
  }
  return inflated.takeBytes();
}

/// Small, so an inflation past the limit stops a chunk after it begins.
const int _chunkBytes = 4096;

final class _BoundedSink implements Sink<List<int>> {
  _BoundedSink(this._into, this._limit);

  final BytesBuilder _into;
  final int _limit;

  @override
  void add(List<int> chunk) {
    if (_into.length + chunk.length > _limit) {
      throw const FormatException('inflates past the limit');
    }
    _into.add(chunk);
  }

  @override
  void close() {}
}
