import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/gen_l10n.dart';

void main() {
  const base = '''
import 'app_localizations_en.dart';
import 'app_localizations_ru.dart';

// ignore_for_file: type=lint

abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = locale;

  final String localeName;

  String get appTitle;

  String get commonShare;

  String commonAlphaOf(String name);

  String serversIn(String folder, int count);

  String positionOf(int position, int total);
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'ru':
      return AppLocalizationsRu();
  }
  throw FlutterError('unsupported');
}
''';

  const english = '''
import 'app_localizations.dart';

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'Verqis';

  @override
  String commonAlphaOf(String name) {
    return '\$name (Alpha)';
  }

  @override
  String serversIn(String folder, int count) {
    return '\$folder: \$count';
  }

  @override
  String positionOf(int position, int total) {
    return '\$position of \$total';
  }

  @override
  String get commonShare => 'Share';
}
''';

  const russian = '''
import 'app_localizations.dart';

/// The translations for Russian (`ru`).
class AppLocalizationsRu extends AppLocalizations {
  AppLocalizationsRu([String locale = 'ru']) : super(locale);

  @override
  String get appTitle => 'Verqis';

  @override
  String commonAlphaOf(String name) {
    return '\$name (Альфа)';
  }

  @override
  String serversIn(String folder, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '\$count серверов',
    );
    return '\$folder: \$_temp0';
  }

  @override
  String positionOf(int position, int total) {
    return 'Из \$total: \${position}-й, \\\$';
  }

  @override
  String get commonShare =>
      'Поделиться: \\'кавычка\\' и "двойные" ' '\\\$5\\n\\u{1F600}';
}
''';

  final tabulated = tabulate({
    'app_localizations.dart': base,
    'app_localizations_en.dart': english,
    'app_localizations_ru.dart': russian,
  });

  test('a plain getter reads its place in the table', () {
    final out = tabulated['lib/l10n/app_localizations.dart']!;
    expect(out, contains('String get appTitle => _text(0);'));
    expect(out, contains('String get commonShare => _text(1);'));
    expect(out, contains('AppLocalizations(String locale, this._messages)'));
  });

  test('a message interpolated in every locale fills its template', () {
    final out = tabulated['lib/l10n/app_localizations.dart']!;
    expect(
      out,
      contains(
        'String commonAlphaOf(String name) => _filled(0, <Object>[name]);',
      ),
    );
    expect(
      out,
      contains(
        'String positionOf(int position, int total) =>'
        ' _filled(1, <Object>[position, total]);',
      ),
    );
  });

  test('a message computed in one locale stays a method of each', () {
    expect(
      tabulated['lib/l10n/app_localizations.dart'],
      contains('String serversIn(String folder, int count);'),
    );
    for (final locale in ['en', 'ru']) {
      expect(
        tabulated['lib/l10n/app_localizations_$locale.dart'],
        contains('String serversIn(String folder, int count) {'),
      );
    }
  });

  test('English keeps its table in code', () {
    final out = tabulated['lib/l10n/app_localizations_en.dart']!;
    expect(out, contains(': super(locale, englishMessages);'));
    expect(
      out,
      endsWith(
        'const MessageTable englishMessages = MessageTable(<String>[\n'
        "  'Verqis',\n"
        "  'Share',\n"
        '], <List<Object>>[\n'
        '  <Object>[0, " (Alpha)"],\n'
        '  <Object>[0, " of ", 1],\n'
        ']);\n',
      ),
    );
    expect(tabulated, isNot(contains('assets/l10n/app_en.json')));
  });

  test('another locale takes its table from an asset', () {
    final out = tabulated['lib/l10n/app_localizations_ru.dart']!;
    expect(
      out,
      contains(
        "AppLocalizationsRu(MessageTable messages, [String locale = 'ru'])"
        ' : super(locale, messages);',
      ),
    );
    expect(out, isNot(contains('String get ')));
    expect(out, isNot(contains('commonAlphaOf')));
    expect(jsonDecode(tabulated['assets/l10n/app_ru.json']!), {
      'strings': ['Verqis', 'Поделиться: \'кавычка\' и "двойные" \$5\n😀'],
      'templates': [
        [0, ' (Альфа)'],
        ['Из ', 1, ': ', 0, r'-й, $'],
      ],
    });
  });

  test('the lookup falls back to English until the table is read', () {
    final out = tabulated['lib/l10n/app_localizations.dart']!;
    expect(out, contains("import 'string_tables.dart';"));
    expect(out, contains('return loadAppLocalizations(locale);'));
    expect(
      out,
      contains(
        '      return withStringTable<AppLocalizations>(\n'
        "        'ru',\n"
        '        AppLocalizationsRu.new,\n'
        '        AppLocalizationsEn.new,\n'
        '      );\n',
      ),
    );
    expect(out, contains('      return AppLocalizationsEn();\n'));
  });

  test('a key a locale does not answer plainly stops the generator', () {
    expect(
      () => tabulate({
        'app_localizations.dart': base,
        'app_localizations_en.dart': english,
        'app_localizations_ru.dart': russian.replaceFirst(
          "String get appTitle => 'Verqis';",
          "String get appTitle => 'Ver' + 'qis';",
        ),
      }),
      throwsA(anything),
    );
  });

  test('an interpolated plain message stops the generator', () {
    expect(() => decodeLiterals(r"'$name'"), throwsFormatException);
  });

  test('a message that only Android shows is kept from gen-l10n', () {
    expect(
      jsonDecode(
        withoutAndroidKeys(
          '{"@@locale": "en", "androidPaused": "Paused", "@androidPaused": {},'
          ' "androidless": "Plain", "@androidless": {}}',
        ),
      ),
      {
        '@@locale': 'en',
        'androidless': 'Plain',
        '@androidless': <String, Object?>{},
      },
    );
  });

  test('a drifted file is named with what happened to it', () {
    expect(
      describeDrift(
        [
          'assets/l10n/app_ru.json',
          'lib/l10n/app_localizations.dart',
          'lib/l10n/app_localizations_de.dart',
        ],
        wanted: {
          'assets/l10n/app_ru.json': '[]',
          'lib/l10n/app_localizations.dart': 'new',
        },
        present: {
          'lib/l10n/app_localizations.dart': 'old',
          'lib/l10n/app_localizations_de.dart': '',
        },
      ),
      [
        'assets/l10n/app_ru.json: missing',
        'lib/l10n/app_localizations.dart: stale',
        'lib/l10n/app_localizations_de.dart: orphaned',
      ],
    );
  });
}
