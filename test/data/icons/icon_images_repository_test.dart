import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/digest.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/icons/icon_images_repository.dart';

import '../storage/in_memory_secure_store.dart';

Map<String, Uint8List> _loaded(Result<Map<String, Uint8List>> result) =>
    switch (result) {
      Success(:final value) => value,
      Failure(:final failure) => fail('expected pictures, got $failure'),
    };

String _digest(Result<String> result) => switch (result) {
  Success(:final value) => value,
  Failure(:final failure) => fail('expected a digest, got $failure'),
};

void main() {
  late InMemorySecureStore store;
  late IconImagesRepository repository;

  setUp(() {
    store = InMemorySecureStore();
    repository = IconImagesRepository(store);
  });

  test('a picture is named by its digest and read back', () async {
    final png = Uint8List.fromList([1, 2, 3]);

    final digest = _digest(await repository.put(png, keep: const {}));

    expect(digest, sha256Hex(png));
    expect(_loaded(await repository.load()), {digest: png});
  });

  test('a picture nobody keeps is dropped with the next one', () async {
    final first = _digest(
      await repository.put(Uint8List.fromList([1]), keep: const {}),
    );
    final second = _digest(
      await repository.put(Uint8List.fromList([2]), keep: {first}),
    );
    final third = _digest(
      await repository.put(Uint8List.fromList([3]), keep: {second}),
    );

    expect(
      _loaded(await repository.load()).keys,
      unorderedEquals([second, third]),
    );
  });

  test('without a list of what to keep nothing is dropped', () async {
    final first = _digest(
      await repository.put(Uint8List.fromList([1]), keep: const {}),
    );
    final second = _digest(
      await repository.put(Uint8List.fromList([2]), keep: null),
    );

    expect(
      _loaded(await repository.load()).keys,
      unorderedEquals([first, second]),
    );
  });

  test('a value that is not base64 is skipped', () async {
    await store.save({'${iconImageKeyPrefix}broken': '***', 'Other': 'x'});

    expect(_loaded(await repository.load()), isEmpty);
  });

  test('a new picture leaves the kept ones as they are stored', () async {
    // The URL alphabet reads the same and would be encoded anew with the other.
    await store.save({
      '${iconImageKeyPrefix}kept': '-_8=',
      '${iconImageKeyPrefix}broken': '***',
      'Other': 'x',
    });

    final digest = _digest(
      await repository.put(Uint8List.fromList([1]), keep: null),
    );

    expect(
      await store.load(),
      isA<Success<Map<String, Object?>>>().having(
        (stored) => stored.value,
        'value',
        {
          '${iconImageKeyPrefix}kept': '-_8=',
          '$iconImageKeyPrefix$digest': 'AQ==',
        },
      ),
    );
  });
}
