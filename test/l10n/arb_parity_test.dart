import 'dart:convert';
import 'dart:io';

import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

import '../../tool/gen_android_strings.dart';

/// Misses `{count, plural, ...}` itself: its branches carry the `{count}`.
final RegExp _placeholder = RegExp(r'\{([A-Za-z_][A-Za-z0-9_]*)\}');
final RegExp _pluralVariable = RegExp(r'\{([A-Za-z_][A-Za-z0-9_]*),\s*plural,');

/// Invisible in a diff and harmful after a copy-paste. Flutter lays out RTL
/// itself.
const Set<int> _bidiControls = <int>{
  0x200e, 0x200f, // the left-to-right and right-to-left marks
  0x202a, 0x202b, 0x202c, 0x202d, 0x202e, // embeddings and overrides
  0x2066, 0x2067, 0x2068, 0x2069, // the isolates
};

bool _hasBidiControl(String value) =>
    value.codeUnits.any(_bidiControls.contains);

/// gen-l10n passes `=1` and `one` as one argument, so neither means «exactly 1».
const Map<String, String> _explicitCategory = <String, String>{
  '=0': 'zero',
  '=1': 'one',
  '=2': 'two',
};

List<({String variable, String category, String text})> _pluralBranches(
  String message,
) {
  final branches = <({String variable, String category, String text})>[];
  for (final plural in _pluralVariable.allMatches(message)) {
    var index = plural.end;
    while (true) {
      final open = message.indexOf('{', index);
      final close = message.indexOf('}', index);
      if (open < 0 || close < open) break;
      final selector = message.substring(index, open).trim();
      var depth = 1;
      var end = open + 1;
      for (; depth > 0; end++) {
        if (message[end] == '{') depth++;
        if (message[end] == '}') depth--;
      }
      branches.add((
        variable: plural.group(1)!,
        category: _explicitCategory[selector] ?? selector,
        text: message.substring(open + 1, end - 1),
      ));
      index = end;
    }
  }
  return branches;
}

/// The branch the generated code picks for [count], as it calls `Intl`.
String _branchFor(int count, Set<String> categories, String locale) {
  String? offered(String category) =>
      categories.contains(category) ? category : null;
  return Intl.pluralLogic(
    count,
    locale: locale,
    zero: offered('zero'),
    one: offered('one'),
    two: offered('two'),
    few: offered('few'),
    many: offered('many'),
    other: 'other',
  );
}

List<String> _placeholdersOf(String message) => <String>{
  ..._placeholder.allMatches(message).map((match) => match.group(1)!),
  ..._pluralVariable.allMatches(message).map((match) => match.group(1)!),
}.toList()..sort();

/// The generated localizations are left out: they declare a getter for every key.
Set<String> _identifiersInSources() {
  final identifier = RegExp(r'[A-Za-z_][A-Za-z0-9_]*');
  final found = <String>{};
  for (final root in const <String>[
    'lib',
    'test',
    'integration_test',
    'test_live',
    'tool',
  ]) {
    for (final entity in Directory(root).listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.path.replaceAll(r'\', '/');
      if (path.contains('lib/l10n/app_localizations')) continue;
      found.addAll(
        identifier
            .allMatches(entity.readAsStringSync())
            .map((match) => match.group(0)!),
      );
    }
  }
  // A native string is named by its resource, which drops the prefix.
  final resource = RegExp(r'(?:R\.(?:string|plurals)\.|@string/)(\w+)');
  for (final entity in Directory(
    'android/app/src/main',
  ).listSync(recursive: true)) {
    final path = entity.path;
    if (entity is! File || !(path.endsWith('.kt') || path.endsWith('.xml'))) {
      continue;
    }
    found.addAll(
      resource
          .allMatches(entity.readAsStringSync())
          .map((match) => androidArbKey(match.group(1)!)),
    );
  }
  return found;
}

Map<String, Object?> _readArb(String code) =>
    jsonDecode(File('lib/l10n/app_$code.arb').readAsStringSync())
        as Map<String, Object?>;

/// A message must be text: a number or a null under a key would pass for an
/// absent placeholder, an empty message or a missing bidi control.
String _messageOf(Map<String, Object?> arb, String key, String code) {
  final value = arb[key];
  if (value is String) return value;
  throw TestFailure('$code.$key is ${value.runtimeType}, not a message');
}

List<String> _messageKeys(Map<String, Object?> arb) =>
    arb.keys.where((key) => !key.startsWith('@')).toList();

void main() {
  final template = _readArb('en');
  final templateKeys = _messageKeys(template);
  final templatePlaceholders = <String, List<String>>{
    for (final key in templateKeys)
      key: _placeholdersOf(_messageOf(template, key, 'en')),
  };
  final codes = AppLocalizations.supportedLocales
      .map((locale) => locale.languageCode)
      .where((code) => code != 'en')
      .toList();

  test('every supported locale has an ARB file', () {
    final files = Directory('lib/l10n')
        .listSync()
        .map((entity) => entity.uri.pathSegments.last)
        .where((name) => name.endsWith('.arb'))
        .toList();

    expect(files.length, AppLocalizations.supportedLocales.length);
  });

  test('the picker and the generated locales are the same list', () {
    final offered = AppLanguage.values
        .map((language) => language.locale)
        .whereType<Locale>()
        .toList();

    expect(offered, AppLocalizations.supportedLocales);
  });

  test('a language other than the system one has a flag and an endonym', () {
    for (final language in AppLanguage.values) {
      final hasLocale = language.locale != null;
      expect(language.flag != null, hasLocale, reason: language.name);
      expect(language.endonym != null, hasLocale, reason: language.name);
      if (language.flag != null) {
        expect(
          File('assets/flags/${language.flag}.png').existsSync(),
          isTrue,
          reason: 'no flag asset for ${language.name}',
        );
      }
    }
  });

  test('every message in the template is named somewhere in the code', () {
    final identifiers = _identifiersInSources();
    final uncalled = templateKeys
        .where((key) => !identifiers.contains(key))
        .toList();

    expect(
      uncalled,
      isEmpty,
      reason: 'nothing asks for ${uncalled.join(', ')}',
    );
  });

  for (final code in codes) {
    group('app_$code.arb', () {
      final arb = _readArb(code);

      test('declares its own locale', () {
        expect(arb['@@locale'], code);
      });

      test('carries the same keys in the same order', () {
        expect(_messageKeys(arb), templateKeys);
      });

      test('keeps every placeholder of the English message', () {
        for (final key in templateKeys) {
          expect(
            _placeholdersOf(_messageOf(arb, key, code)),
            templatePlaceholders[key],
            reason: '$code.$key',
          );
        }
      });

      test('names the number in a plural form that several numbers reach', () {
        final vague = <String>[];
        for (final key in templateKeys) {
          final translation = _messageOf(arb, key, code);
          final branches = _pluralBranches(translation);
          final categories = {for (final branch in branches) branch.category};
          for (final branch in branches) {
            if (branch.text.contains('{${branch.variable}}')) continue;
            final reached = [
              for (var count = 0; count <= 200; count++)
                if (_branchFor(count, categories, code) == branch.category)
                  count,
            ];
            if (reached.length > 1) {
              vague.add('$key: «${branch.text}» stands for ${reached.take(4)}');
            }
          }
        }
        expect(vague, isEmpty);
      });

      test('is free of empty messages and of bidi controls', () {
        for (final key in templateKeys) {
          final translation = _messageOf(arb, key, code);
          expect(translation.trim(), isNotEmpty, reason: '$code.$key');
          expect(_hasBidiControl(translation), isFalse, reason: '$code.$key');
        }
      });
    });
  }
}
