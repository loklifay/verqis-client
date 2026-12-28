import 'package:verqis_client/core/collections.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('merging by key', () {
    test('ours come first and win over theirs under the same key', () {
      final merged = mergedByKey(
        [('a', 1), ('b', 2)],
        [('c', 3), ('a', 9), ('d', 4)],
        (item) => item.$1,
      );

      expect(merged, [('a', 1), ('b', 2), ('c', 3), ('d', 4)]);
    });

    test('a key the file names twice is taken twice', () {
      final merged = mergedByKey(
        [('a', 1)],
        [('b', 2), ('b', 3)],
        (item) => item.$1,
      );

      expect(merged, [('a', 1), ('b', 2), ('b', 3)]);
    });
  });
}
