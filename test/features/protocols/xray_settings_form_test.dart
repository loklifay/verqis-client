import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/data/config/xray_settings.dart';
import 'package:verqis_client/features/protocols/xray_settings_form.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _pump(WidgetTester tester, Map<String, Object?> settings) =>
    tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: XraySettingsForm(settings: settings, onChanged: (_, _) {}),
          ),
        ),
      ),
    );

void main() {
  group('the advanced section', () {
    testWidgets('is changed by any of its own keys', (tester) async {
      for (final key in [
        ...XraySettingKeys.xhttpFineTuning,
        ...XraySettingKeys.xPaddingKeys,
        ...XraySettingKeys.xmuxKeys,
      ]) {
        await _pump(tester, {key: '1'});

        expect(find.text('Changed'), findsOneWidget, reason: key);
      }
    });

    testWidgets('is not changed by what stands outside it', (tester) async {
      for (final key in [
        XraySettingKeys.site,
        XraySettingKeys.xhttpMode,
        XraySettingKeys.xhttpHost,
        XraySettingKeys.xhttpPath,
        XraySettingKeys.xhttpDisableGrpc,
        XraySettingKeys.mkcpTti,
        ...XraySettingKeys.xdriveSecrets,
      ]) {
        await _pump(tester, {key: '1'});

        expect(find.text('Defaults'), findsOneWidget, reason: key);
      }
    });
  });
}
