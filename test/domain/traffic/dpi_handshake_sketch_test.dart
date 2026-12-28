import 'package:verqis_client/domain/traffic/dpi_handshake_sketch.dart';
import 'package:verqis_client/domain/traffic/dpi_strategy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  List<(int, int, DpiPieceKind)> piecesOf(DpiStream stream) => [
    for (final piece in DpiHandshakeSketch.of(stream).pieces)
      (piece.start, piece.end, piece.kind),
  ];

  test('an untouched handshake is one piece', () {
    final sketch = DpiHandshakeSketch.of(const DpiStream());

    expect(piecesOf(const DpiStream()), [(0, 517, DpiPieceKind.plain)]);
    expect(sketch.nameEnd - sketch.nameStart, 'example.com'.length);
  });

  test('midsld cuts inside the second level of the name', () {
    final sketch = DpiHandshakeSketch.of(const DpiStream(split: ['midsld']));

    expect(sketch.pieces.first.end, sketch.nameStart + 3);
  });

  test('a position the handshake has no answer for is dropped', () {
    expect(piecesOf(const DpiStream(split: ['600', '0', 'nowhere'])), [
      (0, 517, DpiPieceKind.plain),
    ]);
  });

  test('disorder sends every piece but the last late', () {
    expect(
      piecesOf(const DpiStream(split: ['1', 'midsld'], disorder: true))
          .map((piece) => piece.$3),
      [DpiPieceKind.late, DpiPieceKind.late, DpiPieceKind.plain],
    );
  });

  group('the decoy', () {
    test('rebuilt under a name of its own stands in for the front piece', () {
      expect(
        piecesOf(
          const DpiStream(
            split: ['-1'],
            fake: true,
            fakeName: 'www.google.com',
          ),
        ),
        [(0, 516, DpiPieceKind.decoy), (516, 517, DpiPieceKind.plain)],
      );
    });

    test('never stands in for a piece holding half the name', () {
      expect(
        piecesOf(const DpiStream(split: ['1', 'midsld'], fake: true))
            .map((piece) => piece.$3),
        everyElement(isNot(DpiPieceKind.decoy)),
      );
    });

    test('edited in place stands in for any piece holding the whole name', () {
      expect(
        piecesOf(const DpiStream(split: ['1', 'endhost'], fake: true))
            .map((piece) => piece.$3),
        [DpiPieceKind.plain, DpiPieceKind.decoy, DpiPieceKind.plain],
      );
    });
  });

  group('records', () {
    test('add a header each and move the name behind them', () {
      final sketch = DpiHandshakeSketch.of(const DpiStream(records: ['10']));

      expect(sketch.length, 522);
      expect(sketch.records, [10]);
      expect(sketch.nameStart, 128);
    });

    test('add none for a repeat or a cut inside the header', () {
      final sketch = DpiHandshakeSketch.of(
        const DpiStream(records: ['1', '5', 'host', 'host']),
      );

      expect(sketch.records, [123]);
      expect(sketch.nameStart, 128);
    });

    test('cut inside the name hide it from a landmark', () {
      expect(piecesOf(const DpiStream(split: ['host'], records: ['midsld'])), [
        (0, 522, DpiPieceKind.plain),
      ]);
    });
  });

  test('a byte beside the stream needs a second piece to follow', () {
    expect(
      DpiHandshakeSketch.of(const DpiStream(outOfBand: true)).outOfBand,
      isFalse,
    );
    expect(
      DpiHandshakeSketch.of(const DpiStream(split: ['1'], outOfBand: true))
          .outOfBand,
      isTrue,
    );
  });
}
