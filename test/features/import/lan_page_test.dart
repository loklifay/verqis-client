import 'dart:io';

import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/data/share/lan_key_receiver.dart';
import 'package:verqis_client/features/import/lan_page.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final template = File(lanPageAsset).readAsStringSync();

  LanPage render({String language = 'en', ThemeMode mode = ThemeMode.system}) =>
      lanPageOf(
        template,
        LanPageContent(
          l10n: lookupAppLocalizations(Locale(language)),
          language: language,
          rightToLeft: language == 'ar',
          light: AppColors.light,
          dark: AppColors.dark,
          mode: mode,
        ),
      );

  test('every mark of the template is filled but the nonce', () {
    final html = render().html;

    expect(
      RegExp(r'\{\{\w+\}\}').allMatches(html).map((match) => match[0]).toSet(),
      {LanPage.nonceMark},
    );
    expect(html, contains('<title>Send to Verqis</title>'));
  });

  test('the page starts in the device mode and carries both palettes', () {
    final html = render(mode: ThemeMode.dark).html;

    expect(html, contains('data-theme="dark"'));
    expect(html, contains('--bg: #'));
    expect('--accent: #'.allMatches(html), hasLength(3));
  });

  test('a right-to-left language turns the page', () {
    expect(render(language: 'ar').html, contains('dir="rtl"'));
  });

  test('no text can close the script it is written into', () {
    final script = render().html.split('<script').last;

    expect(script.indexOf('</script>'), script.lastIndexOf('</script>'));
  });
}
