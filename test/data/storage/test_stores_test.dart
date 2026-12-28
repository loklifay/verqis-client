import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A provider of a store the app keeps on disk, as written in its source.
final RegExp _storeProvider = RegExp(
  r'^(?:Future<)?(?:SecureStore|ChosenFileStore|GeoTablesStore)\??>? (\w+)\(Ref ref\)',
  multiLine: true,
);

final RegExp _overridden = RegExp(r'(\w+)Provider\.override');

void main() {
  test('every store the app keeps on disk is one TestStores replaces', () {
    final declared = {
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File &&
            file.path.endsWith('.dart') &&
            !file.path.endsWith('.g.dart'))
          for (final match in _storeProvider.allMatches(
            file.readAsStringSync(),
          ))
            ?match.group(1),
    };
    final replaced = {
      for (final match in _overridden.allMatches(
        File('test/data/storage/test_stores.dart').readAsStringSync(),
      ))
        ?match.group(1),
    };

    expect(declared, isNotEmpty);
    expect(declared.difference(replaced), isEmpty);
  });
}
