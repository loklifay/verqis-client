import 'dart:convert';
import 'dart:io';

import 'package:verqis_client/core/logging/redaction.dart';
import 'package:flutter_test/flutter_test.dart';

/// The corpus the Windows service redacts against too.
const String _corpusPath = 'test/core/logging/redaction_cases.json';

void main() {
  final Map<String, Object?> corpus =
      jsonDecode(File(_corpusPath).readAsStringSync()) as Map<String, Object?>;

  tearDown(rotateLogAliases);

  group('redactSensitive', () {
    final List<Object?> cases = corpus['cases']! as List<Object?>;

    setUp(() => logAliasKey = null);

    test('the corpus is not empty', () {
      expect(cases, isNotEmpty);
    });

    for (final Object? entry in cases) {
      final Map<String, Object?> testCase = entry! as Map<String, Object?>;
      final String line = testCase['line']! as String;

      test('redacts «$line»', () {
        final String redacted = redactSensitive(line);

        final Object? output = testCase['output'];
        if (output != null) expect(redacted, output);

        for (final Object? hidden
            in testCase['hidden'] as List<Object?>? ?? <Object?>[]) {
          expect(redacted, isNot(contains(hidden as String)));
        }
        for (final Object? kept
            in testCase['kept'] as List<Object?>? ?? <Object?>[]) {
          expect(redacted, contains(kept as String));
        }
      });
    }
  });

  group('redactSensitive with an alias key', () {
    final Map<String, Object?> aliased =
        corpus['aliased']! as Map<String, Object?>;
    final List<Object?> cases = aliased['cases']! as List<Object?>;
    final String key = aliased['key']! as String;

    setUp(
      () => logAliasKey = [
        for (var i = 0; i < key.length; i += 2)
          int.parse(key.substring(i, i + 2), radix: 16),
      ],
    );

    test('the corpus is not empty', () {
      expect(cases, isNotEmpty);
    });

    for (final Object? entry in cases) {
      final Map<String, Object?> testCase = entry! as Map<String, Object?>;
      final String line = testCase['line']! as String;

      test('aliases «$line»', () {
        expect(redactSensitive(line), testCase['output']);
      });
    }

    test('aliases a line already aliased no further', () {
      final String once = redactSensitive(
        'from 198.51.100.7, key yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk=',
      );

      expect(redactSensitive(once), once);
    });
  });

  group('rotateLogAliases', () {
    test('gives the same address another alias', () {
      const String line = 'from 198.51.100.7';
      final String before = redactSensitive(line);
      final int generation = logAliasGeneration;

      rotateLogAliases();

      expect(logAliasGeneration, isNot(generation));
      expect(redactSensitive(line), isNot(before));
      expect(
        redactSensitive(line),
        matches(RegExp(r'^from <ip:[0-9a-f]{6}>$')),
      );
    });
  });

  group('redactSecrets', () {
    test('hides a key, an access identifier and a link', () {
      final String redacted = redactSecrets(
        'key yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk= '
        'id 4c1bd0f4-8a5f-4d0f-9c1e-0f5f8b6a2c31 '
        'link vless://4c1bd0f4@203.0.113.20:443',
      );

      expect(redacted, 'key <redacted> id <redacted> link <redacted>');
    });

    test('keeps the addresses of both families', () {
      const String line =
          'endpoint 198.51.100.7:51820, resolver 2606:4700::1111';

      expect(redactSecrets(line), line);
    });
  });
}
