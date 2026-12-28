import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/text/punycode.dart';
import '../../data/geo/geo_table_format.dart';
import '../../domain/settings/privacy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/private_text.dart';
import 'geo_tables_providers.dart';
import 'rule_labels.dart';

/// What the category [code] of `geosite.dat` holds, with a search through it.
Future<void> showGeoCategorySheet(BuildContext context, String code) =>
    showAppSheet<void>(
      context: context,
      title: code,
      titlePrivacy: PrivacyCategory.rules,
      scrolls: false,
      builder: (context) => _GeoCategory(code: code),
    );

class _GeoCategory extends ConsumerStatefulWidget {
  const _GeoCategory({required this.code});

  final String code;

  @override
  ConsumerState<_GeoCategory> createState() => _GeoCategoryState();
}

class _GeoCategoryState extends ConsumerState<_GeoCategory> {
  final TextEditingController _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final inset = EdgeInsets.symmetric(horizontal: spacing.lg);

    Widget note(String text) => Padding(
      padding: inset,
      child: Text(
        text,
        style: context.typography.body.copyWith(
          color: context.colors.textMuted,
        ),
      ),
    );

    return switch (ref.watch(geoCategoryEntriesProvider(widget.code))) {
      AsyncLoading() => const Center(child: AppProgress()),
      AsyncData(value: final entries?) when entries.isNotEmpty => () {
        final found = _matching(entries);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: inset,
              child: AppTextField(
                controller: _query,
                hint: l10n.ruleListSearch,
                privacy: PrivacyCategory.rules,
                helper: l10n.ruleListNames(entries.length),
                onChanged: (_) => setState(() {}),
              ),
            ),
            SizedBox(height: spacing.sm),
            if (found.isEmpty) note(l10n.ruleListNothingFound),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: found.length,
                itemBuilder: (context, index) => _EntryRow(entry: found[index]),
              ),
            ),
          ],
        );
      }(),
      _ => note(l10n.geoCategoryEmpty),
    };
  }

  List<GeoSiteEntry> _matching(List<GeoSiteEntry> entries) {
    final typed = _query.text.trim().toLowerCase();
    if (typed.isEmpty) return entries;
    final needle = toAsciiDomain(typed) ?? typed;
    return [
      for (final entry in entries)
        if (entry.value.contains(needle)) entry,
    ];
  }
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({required this.entry});

  final GeoSiteEntry entry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: spacing.lg,
        vertical: spacing.xs,
      ),
      child: Row(
        children: [
          Expanded(
            child: PrivateText(
              entry.match == GeoSiteMatch.regex
                  ? entry.value
                  : toUnicodeDomain(entry.value),
              category: PrivacyCategory.rules,
              style: context.typography.mono.copyWith(
                color: colors.textPrimary,
              ),
            ),
          ),
          SizedBox(width: spacing.sm),
          Text(switch (entry.match) {
            GeoSiteMatch.plain => l10n.geoCategoryKeyword,
            GeoSiteMatch.regex => ruleKindLabel(RuleKind.regex, l10n),
            GeoSiteMatch.zone => ruleKindLabel(RuleKind.zone, l10n),
            GeoSiteMatch.name => ruleKindLabel(RuleKind.domain, l10n),
          }, style: context.typography.label.copyWith(color: colors.textMuted)),
        ],
      ),
    );
  }
}
