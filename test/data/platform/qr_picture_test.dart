import 'dart:convert';
import 'dart:typed_data';

import 'package:verqis_client/data/platform/qr_picture.dart';
import 'package:flutter_test/flutter_test.dart';

import 'qr_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('a picked picture', () {
    test('gives up the code drawn on it', () async {
      expect(await readQrFromPicture(await qrPng('vpn://from-a-picture')), [
        'vpn://from-a-picture',
      ]);
    });

    test('is read after being scaled down', () async {
      expect(
        await readQrFromPicture(
          await qrPng('a big photograph', scale: 26, canvasSide: 1700),
        ),
        ['a big photograph'],
      );
    });

    test('that is not a picture at all is not a code', () async {
      expect(
        await readQrFromPicture(Uint8List.fromList(utf8.encode('nonsense'))),
        isEmpty,
      );
    });
  });
}
