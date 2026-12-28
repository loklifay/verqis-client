import 'package:meta/meta.dart';

import 'dpi_strategy.dart';

enum DpiPieceKind {
  plain,

  /// Read by the censor alone: the retransmission carries the real bytes.
  decoy,

  /// Dies on its hop limit and arrives after the pieces behind it.
  late,
}

@immutable
final class DpiSketchPiece {
  const DpiSketchPiece(this.start, this.end, this.kind);

  final int start;
  final int end;
  final DpiPieceKind kind;
}

/// What [DpiStream] does to a typical handshake, mirroring `Stream.Apply` of
/// the router (`dpi/stream.go`) on lengths, not bytes. A picture for the person
/// editing positions: a real handshake places its name where the browser put it.
@immutable
final class DpiHandshakeSketch {
  const DpiHandshakeSketch._({
    required this.length,
    required this.nameStart,
    required this.records,
    required this.pieces,
    required this.outOfBand,
  });

  factory DpiHandshakeSketch.of(DpiStream stream) {
    var length = _helloLength;
    var nameStart = _nameStart;

    // The hello is one record: a cut up to the end of its header adds none.
    final records = [
      for (final boundary in _resolveAll(stream.records, length, nameStart))
        if (boundary > _recordHeader) boundary,
    ];
    final boundaries = <int>[];
    for (final (index, boundary) in records.indexed) {
      boundaries.add(boundary + index * _recordHeader);
    }
    length += records.length * _recordHeader;
    nameStart +=
        records.where((boundary) => boundary <= _nameStart).length *
        _recordHeader;
    // A record header inside the name hides it from the router's search.
    final nameWhole = !records.any(
      (boundary) =>
          boundary > _nameStart && boundary < _nameStart + name.length,
    );

    final cuts = _resolveAll(
      stream.split,
      length,
      nameWhole ? nameStart : null,
    );
    final spans = <(int, int)>[];
    var start = 0;
    for (final cut in cuts) {
      if (cut <= start) continue;
      spans.add((start, cut));
      start = cut;
    }
    spans.add((start, length));

    final rebuilt = stream.fakeName.isNotEmpty;
    final decoyAt = stream.fake && (rebuilt || nameWhole)
        ? _decoyPiece(spans, nameStart, rebuilt: rebuilt)
        : -1;
    return DpiHandshakeSketch._(
      length: length,
      nameStart: nameStart,
      records: boundaries,
      outOfBand: stream.outOfBand && spans.length > 1,
      pieces: [
        for (final (index, (from, to)) in spans.indexed)
          DpiSketchPiece(from, to, switch (index) {
            _ when index == spans.length - 1 => DpiPieceKind.plain,
            _ when index == decoyAt => DpiPieceKind.decoy,
            _ when stream.disorder => DpiPieceKind.late,
            _ => DpiPieceKind.plain,
          }),
      ],
    );
  }

  static const String name = 'example.com';

  /// Lengths of a Chrome handshake padded to 512 bytes, its server name placed
  /// after the fixed fields.
  static const int _helloLength = 517;
  static const int _nameStart = 123;
  static const int _recordHeader = 5;

  final int length;
  final int nameStart;

  /// Where a record header was put, counted in the reframed stream.
  final List<int> records;

  final List<DpiSketchPiece> pieces;

  /// A byte after the first piece, when there is a second one.
  final bool outOfBand;

  int get nameEnd => nameStart + name.length;

  /// A rebuilt decoy stands in for the front piece only, one edited in place
  /// for any piece but the last holding the whole name.
  static int _decoyPiece(
    List<(int, int)> spans,
    int nameStart, {
    required bool rebuilt,
  }) {
    for (final (index, (from, to)) in spans.indexed) {
      if (index == spans.length - 1) break;
      if (rebuilt) return from == 0 && nameStart < to ? index : -1;
      if (from <= nameStart && nameStart + name.length <= to) return index;
    }
    return -1;
  }

  static List<int> _resolveAll(
    List<String> positions,
    int length,
    int? nameStart,
  ) => {
    for (final position in positions)
      if (_resolve(position, length, nameStart) case final int at) at,
  }.toList()..sort();

  /// `Marker.Resolve` of `dpi/marker.go`, with the name found where the sketch
  /// put it, or nowhere.
  static int? _resolve(String text, int length, int? nameStart) {
    if (dpiPositionProblem(text) != null) return null;
    final value = text.trim().toLowerCase();
    final number = int.tryParse(value);
    if (number != null) {
      final at = number < 0 ? number + length : number;
      return at > 0 && at < length ? at : null;
    }

    final cut = value.substring(1).lastIndexOf(RegExp(r'[+-]'));
    final landmark = cut < 0 ? value : value.substring(0, cut + 1);
    final offset = cut < 0 ? 0 : int.parse(value.substring(cut + 1));
    if (landmark == 'method') {
      return offset > 0 && offset < length ? offset : null;
    }
    if (nameStart == null) return null;
    final dot = name.lastIndexOf('.');
    final sld = name.lastIndexOf('.', dot - 1) + 1;
    final at =
        offset +
        switch (landmark) {
          'host' => nameStart,
          'endhost' => nameStart + name.length,
          'sld' => nameStart + sld,
          _ => nameStart + sld + (dot - sld) ~/ 2,
        };
    return at > 0 && at < length ? at : null;
  }
}
