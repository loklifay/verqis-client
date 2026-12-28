import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/data/share/share_export.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/features/share/share_result_view.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/private_cover.dart';

final class _SystemChannel extends SystemChannelDefaults {
  @override
  Future<List<InstalledApp>> installedApps() async => const [];

  @override
  Future<Uint8List?> appIcon(String packageName, {int size = 96}) async => null;

  @override
  Future<bool> setBrightScreen({required bool enabled}) async => true;
}

void main() {
  Future<void> pumpKey(WidgetTester tester) => tester.pumpWidget(
    ProviderScope(
      overrides: [
        systemChannelProvider.overrideWithValue(_SystemChannel()),
        privacyHidesProvider(PrivacyCategory.links).overrideWithValue(true),
      ],
      child: MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(
          body: SingleChildScrollView(
            child: ShareResultView(
              payload: SharePayload(
                text: 'vpn://short',
                fileName: 'server.vpn',
                qrCodes: ['short 1', 'short 2'],
                whole: (text: 'vpn://whole', qrCodes: ['whole 1', 'whole 2']),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Future<void> doubleTap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pump(kDoubleTapMinTime);
    await tester.tap(finder);
    await tester.pump(kDoubleTapTimeout);
  }

  final hold = find.text('Hold to show');

  testWidgets('a short key revealed leaves the full one covered', (
    tester,
  ) async {
    await pumpKey(tester);
    await doubleTap(tester, find.byType(PrivateCover));
    await doubleTap(tester, find.text('•' * 'vpn://short'.length));
    expect(hold, findsNothing);
    expect(find.text('vpn://short'), findsOneWidget);

    await tester.tap(find.text('Full'));
    await tester.pump();

    expect(hold, findsOneWidget);
    expect(find.text('vpn://whole'), findsNothing);
  });

  testWidgets('the next code of a revealed series stays revealed', (
    tester,
  ) async {
    await pumpKey(tester);
    await doubleTap(tester, find.byType(PrivateCover));

    await tester.ensureVisible(find.byTooltip('Next code'));
    await tester.tap(find.byTooltip('Next code'));
    await tester.pump();

    expect(find.text('Code 2 of 2'), findsOneWidget);
    expect(hold, findsNothing);
  });
}
