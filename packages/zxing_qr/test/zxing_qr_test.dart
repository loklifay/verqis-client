import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:zxing_qr/zxing_qr.dart';

void main() {
  test('a blank plane holds no code', () {
    final plane = Uint8List(64 * 48)..fillRange(0, 64 * 48, 0xFF);
    expect(readQrCodes(plane, width: 64, height: 48, rowStride: 64), isEmpty);
  });

  test('a plane shorter than its geometry is refused', () {
    expect(
      () => readQrCodes(Uint8List(10), width: 64, height: 48, rowStride: 64),
      throwsArgumentError,
    );
  });
}
