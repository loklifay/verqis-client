import 'package:verqis_client/shared/widgets/json_view.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('jsonLineTokens', () {
    test('tells a key from a string value', () {
      expect(jsonLineTokens('  "hostName": "203.0.113.20",'), [
        (kind: JsonTokenKind.punctuation, text: '  '),
        (kind: JsonTokenKind.key, text: '"hostName"'),
        (kind: JsonTokenKind.punctuation, text: ': '),
        (kind: JsonTokenKind.string, text: '"203.0.113.20"'),
        (kind: JsonTokenKind.punctuation, text: ','),
      ]);
    });

    test('reads numbers and literals', () {
      expect(
        jsonLineTokens('  "mtu": -1.5e3, "on": true, "off": false, "x": null'),
        [
          (kind: JsonTokenKind.punctuation, text: '  '),
          (kind: JsonTokenKind.key, text: '"mtu"'),
          (kind: JsonTokenKind.punctuation, text: ': '),
          (kind: JsonTokenKind.number, text: '-1.5e3'),
          (kind: JsonTokenKind.punctuation, text: ', '),
          (kind: JsonTokenKind.key, text: '"on"'),
          (kind: JsonTokenKind.punctuation, text: ': '),
          (kind: JsonTokenKind.literal, text: 'true'),
          (kind: JsonTokenKind.punctuation, text: ', '),
          (kind: JsonTokenKind.key, text: '"off"'),
          (kind: JsonTokenKind.punctuation, text: ': '),
          (kind: JsonTokenKind.literal, text: 'false'),
          (kind: JsonTokenKind.punctuation, text: ', '),
          (kind: JsonTokenKind.key, text: '"x"'),
          (kind: JsonTokenKind.punctuation, text: ': '),
          (kind: JsonTokenKind.literal, text: 'null'),
        ],
      );
    });

    test('keeps an escaped quote and what looks like JSON inside a string', () {
      expect(jsonLineTokens(r'    "a \"true\": 1",'), [
        (kind: JsonTokenKind.punctuation, text: '    '),
        (kind: JsonTokenKind.string, text: r'"a \"true\": 1"'),
        (kind: JsonTokenKind.punctuation, text: ','),
      ]);
    });

    test('marks what was hidden', () {
      expect(jsonLineTokens('"id": "<redacted>"'), [
        (kind: JsonTokenKind.key, text: '"id"'),
        (kind: JsonTokenKind.punctuation, text: ': '),
        (kind: JsonTokenKind.redacted, text: '"<redacted>"'),
      ]);
    });
  });
}
