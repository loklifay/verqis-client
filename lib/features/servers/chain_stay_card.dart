import 'dart:async';
import 'dart:isolate';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/geo/country_names.dart';
import '../../data/geo/geo_providers.dart';
import '../../data/geo/geo_store.dart';
import '../../data/install/chain_stay.dart';
import '../../domain/server/multihop.dart';
import '../../domain/settings/privacy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_text_dialog.dart';
import '../traffic/geo_tables_sheet.dart';

/// [countries] and [subnets] with their addresses as the tables of [store] have
/// them now, so saving again renews them. The choice of [current] outlives tables
/// removed since. Throws `GeoTablesFailure` for a country no table holds.
Future<ChainStay> readChainStay(
  GeoTablesStore store,
  ChainStay current, {
  required List<String> countries,
  required List<String> subnets,
}) async {
  final table = countries.isEmpty ? null : await store.readGeoIp();
  if (table == null &&
      countries.isNotEmpty &&
      ChainStay(countries: countries, subnets: subnets).choosesAs(current)) {
    return current;
  }
  return Isolate.run(
    () => chainStayOf(table: table, countries: countries, subnets: subnets),
  );
}

/// The countries and subnets that leave from a server of a chain itself. The
/// choice is the caller's to save.
class ChainStayCard extends ConsumerWidget {
  const ChainStayCard({
    required this.countries,
    required this.subnets,
    required this.onCountries,
    required this.onSubnets,
    super.key,
  });

  final List<String> countries;
  final List<String> subnets;

  /// Null while a save runs.
  final ValueChanged<List<String>>? onCountries;
  final ValueChanged<List<String>>? onSubnets;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final names = countryNamesOf(context, ref);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              AppNavigationTile(
                title: l10n.multihopStayCountries,
                subtitle: countries.isEmpty
                    ? l10n.multihopStayNone
                    : [
                        for (final code in countries)
                          names.nameOf(code) ?? code.toUpperCase(),
                      ].join(', '),
                icon: AppIcons.geoTables,
                onTap: () => unawaited(_pickCountries(context, ref)),
              ),
              AppNavigationTile(
                title: l10n.multihopStaySubnets,
                subtitle: subnets.isEmpty
                    ? l10n.multihopStayNone
                    : subnets.join(', '),
                subtitlePrivacy: subnets.isEmpty
                    ? null
                    : PrivacyCategory.addresses,
                icon: AppIcons.subnets,
                onTap: () => unawaited(_editSubnets(context, ref)),
              ),
            ],
          ),
        ),
        AppHint(title: l10n.multihopStayHint),
      ],
    );
  }

  Future<void> _pickCountries(BuildContext context, WidgetRef ref) async {
    final changed = onCountries;
    if (changed == null) return;
    final l10n = AppLocalizations.of(context);
    final installed = await ref.read(installedGeoTablesProvider.future);
    if (!context.mounted) return;
    final offered = [
      for (final code in installed?.sets.countries ?? const <String>[])
        if (code.length == 2) code,
    ];
    if (offered.isEmpty) return showGeoTablesSheet(context);
    await showAppSheet<void>(
      context: context,
      title: l10n.multihopStayCountries,
      builder: (context) => _Countries(
        offered: {...offered, ...countries}.toList(),
        chosen: countries,
        onChanged: changed,
      ),
    );
  }

  Future<void> _editSubnets(BuildContext context, WidgetRef ref) async {
    final changed = onSubnets;
    if (changed == null) return;
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final typed = await showTextDialog(
      context,
      title: l10n.multihopStaySubnets,
      message: l10n.multihopStaySubnetsMessage,
      hint: l10n.protocolTunnelSubnetHint,
      current: subnets.join(', '),
      privacy: PrivacyCategory.addresses,
    );
    if (typed == null) return;
    final parsed = <String>{};
    for (final entry in typed.split(RegExp(r'[\s,]+'))) {
      if (entry.isEmpty) continue;
      final cidr = normalizeCidr(entry);
      if (cidr == null || cidr.contains(':')) {
        toasts.warning(l10n.protocolTunnelSubnetInvalid(entry));
        return;
      }
      parsed.add(cidr);
    }
    changed(parsed.toList());
  }
}

/// The country names in the language of [context], codes until they load.
CountryNames countryNamesOf(BuildContext context, WidgetRef ref) =>
    ref
        .watch(
          countryNamesProvider(Localizations.localeOf(context).languageCode),
        )
        .value ??
    CountryNames.none;

class _Countries extends ConsumerStatefulWidget {
  const _Countries({
    required this.offered,
    required this.chosen,
    required this.onChanged,
  });

  final List<String> offered;
  final List<String> chosen;
  final ValueChanged<List<String>> onChanged;

  @override
  ConsumerState<_Countries> createState() => _CountriesState();
}

class _CountriesState extends ConsumerState<_Countries> {
  late final Set<String> _chosen = widget.chosen.toSet();

  @override
  Widget build(BuildContext context) {
    final names = countryNamesOf(context, ref);
    String nameOf(String code) => names.nameOf(code) ?? code.toUpperCase();
    final offered = [...widget.offered]
      ..sort((a, b) => nameOf(a).compareTo(nameOf(b)));
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final code in offered)
          AppCheckboxTile(
            title: nameOf(code),
            flush: true,
            value: _chosen.contains(code),
            onChanged: (wanted) {
              setState(() => wanted ? _chosen.add(code) : _chosen.remove(code));
              widget.onChanged(_chosen.toList()..sort());
            },
          ),
      ],
    );
  }
}
