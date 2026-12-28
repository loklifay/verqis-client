import 'dart:convert';

import 'package:verqis_client/data/config/json_read.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('decodeJsonObject', () {
    test('an object comes back as a map', () {
      expect(decodeJsonObject('{"port": 443}'), {'port': 443});
    });

    test('text that is not JSON is null', () {
      expect(decodeJsonObject('vless://example'), isNull);
    });

    test('JSON that is not an object is null', () {
      expect(decodeJsonObject('[1, 2]'), isNull);
      expect(decodeJsonObject('"text"'), isNull);
    });
  });

  group('jsonObjectCopy', () {
    test('nothing put into the copy reaches the original', () {
      final original = decodeJsonObject('{"a": {"b": [{"c": 1}]}}')!;
      final copy = jsonObjectCopy(original);

      final inner = copy['a']! as Map<String, Object?>;
      final list = inner['b']! as List<Object?>;
      (list.first! as Map<String, Object?>)['c'] = 2;
      list.add(3);
      inner['d'] = 4;

      expect(original, {
        'a': {
          'b': [
            {'c': 1},
          ],
        },
      });
    });

    test('a fixed map of one type comes out open to any value', () {
      final copy = jsonObjectCopy(const <String, Map<String, String>>{
        'a': {'b': 'c'},
      });

      (copy['a']! as Map<String, Object?>)['b'] = 1;
      copy['d'] = null;

      expect(copy, {
        'a': {'b': 1},
        'd': null,
      });
    });

    test('numbers and the order of keys are written as they were', () {
      const text =
          '{"b":1.0,"a":1,"c":-0.0,"e":1e+21,"d":9007199254740993,"f":null}';

      expect(jsonEncode(jsonObjectCopy(decodeJsonObject(text)!)), text);
    });
  });

  group('enumNamed', () {
    test('finds the value by its name', () {
      expect(enumNamed(_Side.values, 'right'), _Side.right);
    });

    test('a name of no value and an absent one are null', () {
      expect(enumNamed(_Side.values, 'up'), isNull);
      expect(enumNamed(_Side.values, 'Right'), isNull);
      expect(enumNamed(_Side.values, null), isNull);
    });
  });
}

enum _Side { left, right }
