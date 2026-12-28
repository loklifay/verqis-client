import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/text/search_fold.dart';
import '../../data/geo/country_names.dart';
import '../../data/geo/geo_providers.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/search_field.dart';
import '../icons/icon_picker.dart';
import 'geo_tables_providers.dart';

/// A country not kept costs a fresh 23 MB download to get back.
class GeoCountriesScreen extends ConsumerStatefulWidget {
  const GeoCountriesScreen({super.key});

  @override
  ConsumerState<GeoCountriesScreen> createState() => _GeoCountriesScreenState();
}

class _GeoCountriesScreenState extends ConsumerState<GeoCountriesScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final sets = ref.watch(installedGeoTablesProvider).value?.sets;
    final chosen = ref.watch(geoCountriesProvider).toSet();
    final named = ref.watch(geoCodesInUseProvider).countries;
    final awaited = ref.watch(geoCountriesAwaitedProvider);
    final available = sets?.availableCountries ?? const <String>[];
    final names =
        ref
            .watch(
              countryNamesProvider(
                Localizations.localeOf(context).languageCode,
              ),
            )
            .value ??
        CountryNames.none;

    final needle = foldForSearch(_query.trim());
    String nameOf(String code) => names.nameOf(code) ?? code.toUpperCase();
    final shown = [
      for (final code in available)
        if (names.matches(code, needle)) code,
    ]..sort((a, b) => nameOf(a).compareTo(nameOf(b)));
    final items = _items(
      shown,
      kept: chosen.union(named),
      names: names,
      chosenTitle: l10n.geoCountriesChosen,
      continentTitle: (code) =>
          switch (code) {
            final String continent => names.nameOf(continent),
            null => null,
          } ??
          l10n.geoCountriesOther,
    );

    final kept = [
      for (final code in available)
        if (chosen.contains(code) || named.contains(code)) code,
    ];
    // The local networks' set keeps its ranges but is not a country.
    final countries = kept.where((code) => code.length == 2).length;
    final ranges = kept.fold<int>(
      0,
      (sum, code) => sum + (sets?.prefixesOf(code) ?? 0),
    );

    return AppScreen(
      title: l10n.screenGeoCountries,
      bottom: countries == 0
          ? null
          : AppCard(
              raised: true,
              padding: EdgeInsets.all(context.spacing.md),
              child: Text(
                l10n.geoCountriesSummary(
                  countries,
                  l10n.geoCountriesRanges(ranges),
                ),
                style: context.typography.body,
              ),
            ),
      edgeToEdge: (context, column, end) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: column,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppHint(title: l10n.geoCountriesMessage),
                if (awaited.isNotEmpty) ...[
                  SizedBox(height: context.spacing.md),
                  AppBanner(
                    kind: AppMessageKind.warning,
                    message: l10n.geoCountriesAwaited(
                      awaited.map((code) => code.toUpperCase()).join(', '),
                    ),
                  ),
                ],
                if (available.isNotEmpty) ...[
                  SizedBox(height: context.spacing.md),
                  SearchField(
                    hint: l10n.geoCountriesSearch,
                    query: _query,
                    onQuery: (value) => setState(() => _query = value),
                  ),
                ],
              ],
            ),
          ),
          SizedBox(height: context.spacing.md),
          if (available.isEmpty)
            Padding(
              padding: column + end,
              child: AppEmptyState(
                icon: AppIcons.geoTables,
                title: l10n.geoTablesMissing,
                message: l10n.geoCountriesEmpty,
              ),
            )
          else if (shown.isEmpty)
            Padding(
              padding: column + end,
              child: AppEmptyState(
                icon: AppIcons.search,
                title: l10n.commonNothingFound,
              ),
            )
          else
            Expanded(
              child: ListView.builder(
                padding: column + end,
                itemCount: items.length,
                itemBuilder: (context, index) => switch (items[index]) {
                  _Heading(:final title) => AppSectionHeader(title: title),
                  _Country(:final code) => _CountryRow(
                    code: code,
                    name: names.nameOf(code),
                    ranges: sets?.prefixesOf(code) ?? 0,
                    chosen: chosen.contains(code),
                    // A country a rule names is downloaded even if not chosen.
                    named: named.contains(code),
                    onChanged: (wanted) => _choose(code, wanted: wanted),
                  ),
                },
              ),
            ),
        ],
      ),
    );
  }

  void _choose(String code, {required bool wanted}) {
    final chosen = ref.read(geoCountriesProvider).toSet();
    unawaited(
      ref
          .read(geoCountriesProvider.notifier)
          .choose(wanted ? {...chosen, code} : chosen.difference({code})),
    );
  }
}

sealed class _Item {
  const _Item();
}

final class _Heading extends _Item {
  const _Heading(this.title);

  final String title;
}

final class _Country extends _Item {
  const _Country(this.code);

  final String code;
}

/// What is kept first, then the rest by continent. A code CLDR places on none
/// closes the list.
List<_Item> _items(
  List<String> shown, {
  required Set<String> kept,
  required CountryNames names,
  required String chosenTitle,
  required String Function(String? continent) continentTitle,
}) {
  final first = [
    for (final code in shown)
      if (kept.contains(code)) code,
  ];
  final byContinent = <String?, List<String>>{};
  for (final code in shown) {
    if (kept.contains(code)) continue;
    (byContinent[names.continentOf(code)] ??= []).add(code);
  }
  return [
    if (first.isNotEmpty) ...[
      _Heading(chosenTitle),
      for (final code in first) _Country(code),
    ],
    for (final continent in [...continentCodes, null])
      if (byContinent[continent] case final codes?) ...[
        _Heading(continentTitle(continent)),
        for (final code in codes) _Country(code),
      ],
  ];
}

class _CountryRow extends ConsumerWidget {
  const _CountryRow({
    required this.code,
    required this.name,
    required this.ranges,
    required this.chosen,
    required this.named,
    required this.onChanged,
  });

  final String code;

  /// Null where the names would not load: the code stands in.
  final String? name;
  final int ranges;
  final bool chosen;
  final bool named;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final flags = ref.watch(flagCountriesProvider).value ?? const <String>[];
    final ranged = '${code.toUpperCase()} · ${l10n.geoCountriesRanges(ranges)}';
    final subtitle = named ? '$ranged · ${l10n.geoCountriesNamed}' : ranged;

    return AppCheckboxTile(
      title: name ?? code.toUpperCase(),
      subtitle: subtitle,
      leading: flags.contains(code)
          ? Image.asset(
              'assets/flags/$code.png',
              width: AppIconSize.md,
              filterQuality: FilterQuality.medium,
            )
          : null,
      value: chosen || named,
      onChanged: named ? null : onChanged,
    );
  }
}
