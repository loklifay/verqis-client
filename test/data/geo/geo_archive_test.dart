import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/geo/geo_archive.dart';

/// A zip of one entry, written by hand.
Uint8List zipOf(
  String name,
  List<int> content, {
  bool deflate = true,
  int entries = 1,
  int flags = 0,
  int? declaredLength,
}) {
  final data = deflate
      ? ZLibCodec(raw: true).encode(content)
      : List<int>.from(content);
  final method = deflate ? 8 : 0;
  final letters = name.codeUnits;
  final out = BytesBuilder();

  void write16(int value) => out.add(<int>[value & 0xff, value >> 8 & 0xff]);
  void write32(int value) => out.add(<int>[
    value & 0xff,
    value >> 8 & 0xff,
    value >> 16 & 0xff,
    value >> 24 & 0xff,
  ]);

  write32(0x04034b50);
  write16(20);
  write16(flags);
  write16(method);
  write32(0);
  write32(0);
  write32(data.length);
  write32(declaredLength ?? content.length);
  write16(letters.length);
  write16(0);
  out.add(letters);
  out.add(data);

  final directoryAt = out.length;
  write32(0x02014b50);
  write16(20);
  write16(20);
  write16(flags);
  write16(method);
  write32(0);
  write32(0);
  write32(data.length);
  write32(declaredLength ?? content.length);
  write16(letters.length);
  write16(0);
  write16(0);
  write16(0);
  write16(0);
  write32(0);
  write32(0);
  out.add(letters);

  final directoryLength = out.length - directoryAt;
  write32(0x06054b50);
  write16(0);
  write16(0);
  write16(entries);
  write16(entries);
  write32(directoryLength);
  write32(directoryAt);
  write16(0);
  return out.takeBytes();
}

void main() {
  final content = Uint8List.fromList(
    List<int>.generate(4096, (index) => index % 251),
  );

  test('the one entry comes back byte for byte', () {
    final archive = zipOf('dlc.dat', content);

    expect(archive.length, lessThan(content.length));
    expect(inflateGeoArchive(archive, expecting: 'dlc.dat'), content);
  });

  test('an entry stored rather than deflated is read too', () {
    final archive = zipOf('dlc.dat', content, deflate: false);

    expect(inflateGeoArchive(archive, expecting: 'dlc.dat'), content);
  });

  group('what it refuses', () {
    test('an archive holding something else', () {
      expect(
        () => inflateGeoArchive(
          zipOf('other.dat', content),
          expecting: 'dlc.dat',
        ),
        throwsA(isA<GeoArchiveException>()),
      );
    });

    test('an archive of more than one entry', () {
      expect(
        () => inflateGeoArchive(
          zipOf('dlc.dat', content, entries: 2),
          expecting: 'dlc.dat',
        ),
        throwsA(isA<GeoArchiveException>()),
      );
    });

    test('an entry that declares its size after itself', () {
      expect(
        () => inflateGeoArchive(
          zipOf('dlc.dat', content, flags: 0x08),
          expecting: 'dlc.dat',
        ),
        throwsA(isA<GeoArchiveException>()),
      );
    });

    test('an entry that inflated to another size', () {
      expect(
        () => inflateGeoArchive(
          zipOf('dlc.dat', content, declaredLength: content.length + 1),
          expecting: 'dlc.dat',
        ),
        throwsA(isA<GeoArchiveException>()),
      );
    });

    test('a file that is not a zip at all', () {
      expect(
        () => inflateGeoArchive(content, expecting: 'dlc.dat'),
        throwsA(isA<GeoArchiveException>()),
      );
    });

    test('an archive cut short', () {
      final archive = zipOf('dlc.dat', content);

      expect(
        () => inflateGeoArchive(
          Uint8List.sublistView(archive, 0, archive.length - 8),
          expecting: 'dlc.dat',
        ),
        throwsA(isA<GeoArchiveException>()),
      );
    });
  });
}
