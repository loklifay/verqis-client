import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/desktop/service_client.dart';
import '../data/desktop/service_providers.dart';
import '../features/home/connection_providers.dart';
import '../features/servers/provider_geo_tables_providers.dart';
import '../features/servers/provider_rules_providers.dart';
import '../features/traffic/geo_tables_background.dart';
import '../features/traffic/geo_tables_providers.dart';
import '../features/traffic/geo_tables_sheet.dart';
import '../features/traffic/rule_list_providers.dart';
import '../l10n/app_localizations.dart';

/// Re-mirrors the tables whenever the service returns (an uninstall takes its
/// copy), re-cuts the categories ahead of any connection, tidies the rule
/// lists, and offers a reconnect after a background update.
class GeoTablesUpkeep extends ConsumerWidget {
  const GeoTablesUpkeep({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen<AsyncValue<ServiceStatus>>(desktopServiceStatusProvider, (
      previous,
      next,
    ) {
      if (next.value != ServiceStatus.ready) return;
      unawaited(
        ref.read(geoTablesControllerProvider.notifier).mirrorToService(),
      );
      unawaited(_keepProviderTables(ref));
      unawaited(_keepRuleLists(ref));
    });
    ref.listen(providerRulesControllerProvider, (_, _) {
      unawaited(_keepProviderTables(ref));
    });
    ref.listen(runningTunnelConfigProvider, (_, _) {
      unawaited(_keepProviderTables(ref));
      unawaited(_keepRuleLists(ref));
    });
    ref.listen(ruleListsStoredProvider, (previous, next) {
      if (setEquals(previous?.value, next.value)) return;
      unawaited(_keepProviderTables(ref));
      unawaited(_keepRuleLists(ref));
    });
    ref.listen(
      geoTablesBackgroundProvider.select((state) => state.installedAt),
      (_, installedAt) {
        if (installedAt == null) return;
        final l10n = AppLocalizations.of(context);
        offerGeoTablesReconnect(ref, l10n, l10n.geoTablesUpdatedInBackground);
      },
    );
    // Watched, not listened to, so the first frame reconciles too.
    ref.watch(geoCodesInUseProvider);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(ref.read(geoTablesControllerProvider.notifier).reconcile());
    });
    return child;
  }

  static Future<void> _keepRuleLists(WidgetRef ref) => ref
      .read(ruleListFilesProvider.notifier)
      .upkeep(
        running: ref.read(runningSessionFilesProvider).lists,
        toService:
            ref.read(desktopServiceStatusProvider).value == ServiceStatus.ready,
      );

  static Future<void> _keepProviderTables(WidgetRef ref) async {
    final states = ref.read(providerRulesControllerProvider).value;
    if (states == null) return;
    await ref
        .read(providerGeoTablesControllerProvider.notifier)
        .upkeep(
          states.values,
          running: ref.read(runningSessionFilesProvider).tables,
          toService:
              ref.read(desktopServiceStatusProvider).value ==
              ServiceStatus.ready,
        );
  }
}
