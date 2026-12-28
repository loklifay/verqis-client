import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/data/config/xray_settings.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/features/protocols/xray_entrance_cards.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _pump(WidgetTester tester, Widget card) => tester.pumpWidget(
  MaterialApp(
    theme: buildAppTheme(palette: AppColors.dark),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: SingleChildScrollView(child: card)),
  ),
);

void main() {
  group('the MASQUE card', () {
    testWidgets('turns the entrance on in the form', (tester) async {
      final turned = <bool>[];
      await _pump(
        tester,
        XrayMasqueCard(
          settings: const {},
          readOnly: false,
          onChanged: turned.add,
          onPortChanged: (_) {},
        ),
      );

      await tester.tap(find.text('MASQUE'));

      expect(turned, [true]);
    });

    testWidgets('beside mKCP asks for a port of its own', (tester) async {
      final ports = <String>[];
      await _pump(
        tester,
        XrayMasqueCard(
          settings: const {
            XraySettingKeys.transport: 'mkcp',
            XraySettingKeys.masque: true,
          },
          readOnly: false,
          onChanged: (_) {},
          onPortChanged: ports.add,
        ),
      );

      expect(find.textContaining('a port of its own, 8443'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '9443');

      expect(ports, ['9443']);
    });

    testWidgets('refuses the main port as a port of its own', (tester) async {
      await _pump(
        tester,
        XrayMasqueCard(
          settings: const {
            XraySettingKeys.transport: 'mkcp',
            XraySettingKeys.masque: true,
            XraySettingKeys.masquePort: '443',
          },
          readOnly: false,
          onChanged: (_) {},
          onPortChanged: (_) {},
        ),
      );

      expect(
        find.text('A port from 1 to 65535 other than the main one'),
        findsOneWidget,
      );
    });
  });

  testWidgets('the XDRIVE card asks Google before turning on', (tester) async {
    final turned = <bool>[];
    var connects = 0;
    await _pump(
      tester,
      XrayXdriveCard(
        settings: const {},
        readOnly: false,
        onChanged: turned.add,
        onConnect: () => connects++,
      ),
    );

    await tester.tap(find.text('XDRIVE'));

    expect(turned, isEmpty);
    expect(connects, 1);
  });

  testWidgets('a granted XDRIVE card offers to reissue the access', (
    tester,
  ) async {
    var connects = 0;
    await _pump(
      tester,
      XrayXdriveCard(
        settings: const {
          XraySettingKeys.xdriveClientId: 'id',
          XraySettingKeys.xdriveClientSecret: 's',
          XraySettingKeys.xdriveRefreshToken: '1//r',
          XraySettingKeys.xdriveFolder: 'folder',
        },
        readOnly: false,
        onChanged: (_) {},
        onConnect: () => connects++,
      ),
    );

    expect(find.text('Google Drive is connected'), findsOneWidget);
    await tester.tap(find.text('Reissue storage access'));

    expect(connects, 1);
  });

  testWidgets('a granted bucket names itself on the XDRIVE card', (
    tester,
  ) async {
    await _pump(
      tester,
      XrayXdriveCard(
        settings: const {
          XraySettingKeys.xdriveStorage: XrayXdriveStorages.s3,
          XraySettingKeys.xdriveS3Endpoint: 'https://storage.example.com',
          XraySettingKeys.xdriveS3Bucket: 'exchange',
          XraySettingKeys.xdriveS3AccessKey: 'AKIAIOSFODNN7EXAMPLE',
          XraySettingKeys.xdriveS3SecretKey: 'secret',
          XraySettingKeys.xdriveFolder: 'x-a1b2c3d4',
        },
        readOnly: false,
        onChanged: (_) {},
        onConnect: () {},
      ),
    );

    expect(find.text('S3 bucket connected'), findsOneWidget);
    expect(find.text('Google Drive is connected'), findsNothing);
  });

  testWidgets('the choice of the entrance offers the ones the access has', (
    tester,
  ) async {
    final chosen = <XrayEntrance>[];
    await _pump(
      tester,
      XrayEntranceChoice(
        client: const XrayClientConfig(
          nativeConfig: '{}',
          entrances: {XrayEntrance.masque: '{}'},
        ),
        onChanged: chosen.add,
      ),
    );

    expect(find.text('XDRIVE'), findsNothing);
    await tester.tap(find.text('MASQUE'));

    expect(chosen, [XrayEntrance.masque]);
  });
}
