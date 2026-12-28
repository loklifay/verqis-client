import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/app/locale_resolution.dart';
import 'package:verqis_client/l10n/app_localizations.dart';

void main() {
  const supported = AppLocalizations.supportedLocales;

  test('a system locale nobody translated falls back to English', () {
    expect(
      resolveAppLocale(const [Locale('C')], supported),
      const Locale('en'),
    );
    expect(resolveAppLocale(const [], supported), const Locale('en'));
    expect(resolveAppLocale(null, supported), const Locale('en'));
  });

  test('a supported language is taken, region or not', () {
    expect(
      resolveAppLocale(const [Locale('ru', 'RU')], supported),
      const Locale('ru'),
    );
  });

  test('the first supported language of the list wins', () {
    expect(
      resolveAppLocale(const [Locale('xx'), Locale('de')], supported),
      const Locale('de'),
    );
  });
}
