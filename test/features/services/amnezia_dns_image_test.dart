import 'dart:async';

import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/features/services/amnezia_dns_image.dart';
import 'package:verqis_client/features/settings/dns_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/toast/toast_queue.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('an outdated image is built again for the server it names', (
    tester,
  ) async {
    final rebuilt = <String>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dnsControllerProvider.overrideWith(() => _Dns(rebuilt))],
        child: MaterialApp(
          theme: buildAppTheme(palette: AppColors.dark),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: AmneziaDnsImage(serverId: 'server')),
        ),
      ),
    );
    await tester.pump();

    expect(find.textContaining('old build'), findsOneWidget);
    await tester.tap(find.text('Update image'));
    await tester.pump();

    expect(rebuilt, ['server']);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(AmneziaDnsImage)),
    );
    expect(
      container.read(toastQueueProvider).visible.map((toast) => toast.title),
      ['AmneziaDNS image updated'],
    );
  });

  testWidgets('the outcome is told with the section gone', (tester) async {
    final built = Completer<void>();
    final container = ProviderContainer(
      overrides: [
        dnsControllerProvider.overrideWith(() => _Dns([], built.future)),
      ],
    );
    addTearDown(container.dispose);
    Future<void> show(Widget body) => tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildAppTheme(palette: AppColors.dark),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: body),
        ),
      ),
    );
    await show(const AmneziaDnsImage(serverId: 'server'));
    await tester.pump();
    await tester.tap(find.text('Update image'));
    await tester.pump();

    await show(const SizedBox.shrink());
    built.complete();
    await tester.pump();

    expect(
      container.read(toastQueueProvider).visible.map((toast) => toast.title),
      ['AmneziaDNS image updated'],
    );
  });
}

class _Dns extends DnsController {
  _Dns(this.rebuilt, [this.building]);

  final List<String> rebuilt;
  final Future<void>? building;

  @override
  Future<Result<void>> rebuildAmneziaDnsImage(String serverId) async {
    rebuilt.add(serverId);
    await building;
    return const Result.success(null);
  }
}
