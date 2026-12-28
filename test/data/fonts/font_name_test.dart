import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/fonts/font_name.dart';

void main() {
  test('a bundled font names its family', () {
    expect(
      fontFamilyOf(File('assets/fonts/InterVariable.ttf').readAsBytesSync()),
      'Inter Variable',
    );
    expect(
      fontFamilyOf(
        File('assets/fonts/JetBrainsMono-Regular.ttf').readAsBytesSync(),
      ),
      'JetBrains Mono',
    );
  });

  test('a collection answers for its first face', () {
    final face = File('assets/fonts/InterVariable.ttf').readAsBytesSync();
    final header = ByteData(16)
      ..setUint32(0, 0x74746366)
      ..setUint32(4, 0x00010000)
      ..setUint32(8, 1)
      ..setUint32(12, 16);
    final shifted = _shiftedFace(face, by: 16);

    expect(
      fontFamilyOf(
        Uint8List.fromList([...header.buffer.asUint8List(), ...shifted]),
      ),
      'Inter Variable',
    );
  });

  test('a picture, an empty file and a cut-off font are not fonts', () {
    final face = File('assets/fonts/InterVariable.ttf').readAsBytesSync();

    expect(
      fontFamilyOf(Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0, 0, 0, 0])),
      isNull,
    );
    expect(fontFamilyOf(Uint8List(0)), isNull);
    expect(fontFamilyOf(Uint8List.sublistView(face, 0, 64)), isNull);
  });
}

/// A collection's offsets count from its own start, so a face moved behind a
/// header has every table offset moved with it.
Uint8List _shiftedFace(Uint8List face, {required int by}) {
  final copy = Uint8List.fromList(face);
  final data = ByteData.sublistView(copy);
  final tables = data.getUint16(4);
  for (var index = 0; index < tables; index++) {
    final offset = 12 + index * 16 + 8;
    data.setUint32(offset, data.getUint32(offset) + by);
  }
  return copy;
}
