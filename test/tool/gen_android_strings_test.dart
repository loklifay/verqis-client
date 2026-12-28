import 'package:flutter_test/flutter_test.dart';

import '../../tool/gen_android_strings.dart';

void main() {
  group('a key', () {
    test('with the prefix becomes the resource without it', () {
      expect(androidResourceName('androidPaused'), 'paused');
      expect(androidResourceName('androidVpnGranted'), 'vpnGranted');
      expect(androidArbKey('vpnGranted'), 'androidVpnGranted');
    });

    test('that only starts with the word is left to Flutter', () {
      expect(androidResourceName('androidish'), isNull);
      expect(androidResourceName('android'), isNull);
      expect(androidResourceName('homeConnect'), isNull);
    });
  });

  /// The framework looks Indonesian up under the code ISO withdrew.
  test('Indonesian goes to values-in and English to values', () {
    expect(androidValuesDirectory('id'), 'values-in');
    expect(androidValuesDirectory('en'), 'values');
    expect(androidValuesDirectory('ru'), 'values-ru');
  });

  test('only the prefixed keys are written, escaped the way aapt reads', () {
    final xml = renderStrings(
      {
        'homeConnect': 'Connect',
        'androidWidgetDescription': "Activer depuis l'écran & <ici>",
        'androidLabel': '@home "quoted"',
      },
      ['androidWidgetDescription', 'androidLabel'],
      source: 'app_fr.arb',
    );

    expect(xml, isNot(contains('homeConnect')));
    expect(
      xml,
      contains(
        '<string name="widgetDescription">'
        r"Activer depuis l\'écran &amp; &lt;ici&gt;</string>",
      ),
    );
    expect(xml, contains(r'<string name="label">\@home \"quoted\"</string>'));
  });

  test('a literal percent sign is not taken for a format', () {
    final xml = renderStrings(
      {'androidShare': '100% of it'},
      ['androidShare'],
      source: 'app_en.arb',
    );

    expect(
      xml,
      contains('<string name="share" formatted="false">100% of it</string>'),
    );
  });

  group('a plural', () {
    test('becomes one item per category, with the count as %d', () {
      final xml = renderStrings(
        {
          'androidLeft':
              '{count, plural, one{Осталась {count} минута} '
              'few{Осталось {count} минуты} other{Осталось {count} минуты}}',
        },
        ['androidLeft'],
        source: 'app_ru.arb',
      );

      expect(xml, contains('<plurals name="left">'));
      expect(xml, contains('<item quantity="one">Осталась %d минута</item>'));
      expect(xml, contains('<item quantity="few">Осталось %d минуты</item>'));
      expect(xml, contains('<item quantity="other">Осталось %d минуты</item>'));
    });

    test('with an exact branch is refused: Android has no place for it', () {
      expect(
        () => pluralBranches(
          'androidLeft',
          '{count, plural, =1{One} other{{count} left}}',
        ),
        throwsFormatException,
      );
    });

    test('inside a longer message is refused rather than half carried', () {
      expect(
        () => pluralBranches(
          'androidLeft',
          '{count, plural, other{{count} left}} and more',
        ),
        throwsFormatException,
      );
    });
  });

  test('a placeholder other than a plural count is refused', () {
    expect(
      () => renderStrings(
        {'androidHello': 'Hello, {name}'},
        ['androidHello'],
        source: 'app_en.arb',
      ),
      throwsFormatException,
    );
  });

  test('a declared placeholder is numbered by the template, in any order', () {
    final files = androidResourceFiles({
      'en': {
        'androidEnds': '{name} ends {date}, 100%',
        '@androidEnds': {
          'placeholders': {
            'name': {'type': 'String'},
            'date': {'type': 'String'},
          },
        },
      },
      'ja': {'androidEnds': '{date}に{name}が終了'},
    });

    expect(
      files['android/app/src/main/res/values/strings.xml'],
      contains(r'<string name="ends">%1$s ends %2$s, 100%%</string>'),
    );
    expect(
      files['android/app/src/main/res/values-ja/strings.xml'],
      contains(r'<string name="ends">%2$sに%1$sが終了</string>'),
    );
  });

  test('every locale gets a file, and the system list names each once', () {
    final files = androidResourceFiles({
      'en': {'androidOk': 'OK', 'homeConnect': 'Connect'},
      'id': {'androidOk': 'OK'},
    });

    expect(
      files.keys,
      unorderedEquals([
        'android/app/src/main/res/values/strings.xml',
        'android/app/src/main/res/values-in/strings.xml',
        'android/app/src/main/res/xml/locales_config.xml',
      ]),
    );
    final localeConfig =
        files['android/app/src/main/res/xml/locales_config.xml']!;
    expect(localeConfig, contains('<locale android:name="en"/>'));
    expect(localeConfig, contains('<locale android:name="id"/>'));
  });
}
