import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/setting_links.dart';
import '../../core/text/keyboard_layout.dart';
import '../../core/text/search_fold.dart';
import '../../l10n/app_localizations.dart';
import 'setting_registry.dart';

/// Title matches first. Every word has to be found in one of [languages].
List<SettingLink> searchSettings(
  String query, {
  required Iterable<SettingLink> among,
  required List<AppLocalizations> languages,
}) {
  final words = searchWords(query);
  if (words.isEmpty) return const <SettingLink>[];

  final byTitle = <SettingLink>[];
  final elsewhere = <SettingLink>[];
  for (final link in among) {
    var found = false;
    var titled = false;
    for (final l10n in languages) {
      final (:id, :title, :text) = _searchable(link, l10n);
      if (!words.every(text.contains)) continue;
      found = true;
      if (words.every((word) => title.contains(word) || id.contains(word))) {
        titled = true;
        break;
      }
    }
    if (titled) {
      byTitle.add(link);
    } else if (found) {
      elsewhere.add(link);
    }
  }
  return <SettingLink>[...byTitle, ...elsewhere];
}

/// [retyped] names the query that found them when only typing it on another
/// keyboard layout did: `ыуеештпы` finds what `settings` finds.
typedef SettingSearchResult = ({List<SettingLink> found, String? retyped});

/// [searchSettingsAnyLayout] over the settings offered here, read in the
/// language of the app and in English.
SettingSearchResult searchOfferedSettings(
  BuildContext context,
  WidgetRef ref,
  String query,
) => _searchWhere(context, query, (link) => settingOffered(link, ref.watch));

/// The same over what stays hidden until another setting is turned on.
SettingSearchResult searchWaitingSettings(
  BuildContext context,
  WidgetRef ref,
  String query,
) => _searchWhere(
  context,
  query,
  (link) => settingWaitingFor(link, ref.watch) != null,
);

SettingSearchResult _searchWhere(
  BuildContext context,
  String query,
  bool Function(SettingLink link) test,
) => searchSettingsAnyLayout(
  query,
  among: SettingLink.values.where(test).toList(),
  languages: [
    AppLocalizations.of(context),
    if (Localizations.localeOf(context).languageCode != 'en') _english,
  ],
);

SettingSearchResult searchSettingsAnyLayout(
  String query, {
  required Iterable<SettingLink> among,
  required List<AppLocalizations> languages,
}) {
  final found = searchSettings(query, among: among, languages: languages);
  if (found.isNotEmpty) return (found: found, retyped: null);
  for (final reading in otherLayoutReadings(query.trim())) {
    final again = searchSettings(reading, among: among, languages: languages);
    if (again.isNotEmpty) return (found: again, retyped: reading);
  }
  return (found: const <SettingLink>[], retyped: null);
}

String _normalized(String text) => searchWords(text).join(' ');

/// One instance, so that what is read from it is kept.
final AppLocalizations _english = lookupAppLocalizations(const Locale('en'));

typedef _Searchable = ({String id, String title, String text});

/// What a query is matched against, read once per setting and language. Kept
/// on the language object, so a switch of language reads afresh and the old
/// texts go with it.
final Expando<Map<SettingLink, _Searchable>> _searchables = Expando();

_Searchable _searchable(SettingLink link, AppLocalizations l10n) =>
    (_searchables[l10n] ??= {})[link] ??= () {
      final id = link.id.toLowerCase();
      final labels = link.labels(l10n);
      final title = _normalized(labels.title);
      return (
        id: id,
        title: title,
        text: <String>[
          id,
          title,
          _normalized(labels.description ?? ''),
          for (final ancestor in link.ancestors)
            _normalized(ancestor.labels(l10n).title),
        ].join(' '),
      );
    }();
