import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/install/amnezia_dns_upstream.dart';
import 'package:verqis_client/data/install/dns_configurator.dart';
import 'package:verqis_client/features/services/amnezia_dns_health.dart';
import 'package:verqis_client/features/services/upstream_editor.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const quad9 = UpstreamResolver(address: '9.9.9.9', port: 853);
  const cloudflare = UpstreamResolver(address: '1.1.1.1', port: 853);

  Future<void> pumpHealth(
    WidgetTester tester, {
    required Set<UpstreamResolver> silent,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildAppTheme(palette: AppColors.dark),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  UpstreamResolverRows(
                    resolvers: const [quad9, cloudflare],
                    silent: silent,
                  ),
                  AmneziaDnsHealth(
                    serverId: 'server',
                    health: const Result.success(DnsHealth.ready),
                    forwarding: const Result.success((
                      recursive: false,
                      upstream: UpstreamZone(
                        tls: true,
                        resolvers: [quad9, cloudflare],
                      ),
                      file: '',
                      ipv6: false,
                    )),
                    checking: false,
                    silent: silent,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('a resolver silent alone is marked, and the spare said lost', (
    tester,
  ) async {
    await pumpHealth(tester, silent: {quad9});

    expect(find.text('853 · Not answering'), findsOneWidget);
    expect(find.text('853'), findsOneWidget);
    expect(
      find.text(
        '1 of 2 resolvers answer the server. '
        'Names resolve, but without a spare.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('a set that answers whole reads as ready', (tester) async {
    await pumpHealth(tester, silent: const {});

    expect(find.textContaining('Not answering'), findsNothing);
    expect(
      find.text('The server reaches them over TLS, and they answer.'),
      findsOneWidget,
    );
  });
}
