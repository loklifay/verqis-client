import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../app/routes.dart';
import '../../core/result.dart';
import '../../data/share/file_exchange.dart';
import '../../data/share/share_providers.dart';
import '../../data/traffic/rule_list_index.dart';
import '../../data/traffic/site_list_codec.dart';
import '../../domain/traffic/rule_draft.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/share/import_strategy.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_modal.dart';
import '../../shared/widgets/message_kind.dart';
import '../settings/settings_profiles_providers.dart';
import 'rule_list_providers.dart';
import 'traffic_providers.dart';

const String _siteListFileName = 'verqis-sites.json';

/// [share] hands the file over instead of asking for a place to put it.
Future<void> exportSiteList(
  BuildContext context,
  WidgetRef ref, {
  bool share = false,
}) async {
  final l10n = AppLocalizations.of(context);
  final toasts = ref.read(toastQueueProvider.notifier);
  final policy = ref.read(editedTrafficPolicyProvider) ?? TrafficPolicy.empty;
  // Read ahead of the lookups: an edit made during them may drop a file.
  final files = await readRuleListFiles(
    policy.rules,
    ref.read(ruleListReaderProvider),
  );
  if (!context.mounted) return;

  // A rule of a switched-off category is off in everything but its own switch.
  var rules = [
    for (final rule in policy.rules)
      policy.isGroupEnabled(rule.groupId)
          ? rule
          : rule.copyWith(enabled: false),
  ];
  final kept = await encodeExpandedSiteList(rules, files: files);
  if (!context.mounted) return;
  if (kept.written == 0) {
    toasts.error(l10n.splitRulesExportEmpty);
    return;
  }
  if (kept.skipped > 0 || kept.disabled > 0) {
    final whole = await _askAboutLosses(context, l10n, kept);
    if (whole == null || !context.mounted) return;
    if (!whole) rules = policy.activeRules;
  }

  // Names from lists go without addresses, asking each of them would take an hour.
  final names = namesForOriginal(rules);
  // A wait worth naming: past one batch the lookups take seconds.
  if (names.length > resolveBatch) {
    toasts.info(l10n.splitRulesExportResolving(names.length));
  }
  final resolved = await resolveNames(rules, ref.read(hostResolverProvider));
  if (!context.mounted) return;
  // The format knows no lists, so each goes as the names it holds.
  final written = await encodeExpandedSiteList(
    rules,
    files: files,
    resolved: resolved,
  );
  if (!context.mounted) return;

  if (share) {
    await ref
        .read(fileExchangeProvider)
        .shareTextFile(fileName: _siteListFileName, text: written.json);
  } else {
    final saved = await ref
        .read(fileExchangeProvider)
        .saveTextFile(fileName: _siteListFileName, text: written.json);
    final message = savedMessage(toasts, l10n, saved, l10n.splitRulesExported);
    if (message == null) return;
    toasts.success(message);
  }
}

/// What the format of [kept] does not carry. False leaves the switched-off
/// rules out, null calls the export off.
Future<bool?> _askAboutLosses(
  BuildContext context,
  AppLocalizations l10n,
  SiteListExport kept,
) => showAppDialog<bool>(
  context: context,
  builder: (context) => AppDialog(
    title: l10n.splitRulesExportLossTitle,
    icon: AppIcons.exportConfig,
    message: [
      if (kept.skipped > 0) l10n.splitRulesExportSkipped(kept.skipped),
      if (kept.disabled > 0) l10n.splitRulesExportDisabled(kept.disabled),
    ].join('\n\n'),
    answers: [
      AppAnswer.dismiss(
        label: l10n.commonCancel,
        onPressed: () => Navigator.of(context).pop(),
      ),
      if (kept.disabled > 0 && kept.written > kept.disabled)
        AppAnswer.alternative(
          label: l10n.splitRulesExportActive,
          onPressed: () => Navigator.of(context).pop(false),
        ),
      AppAnswer(
        label: l10n.splitRulesExportAll,
        onPressed: () => Navigator.of(context).pop(true),
      ),
    ],
  ),
);

/// Read, asked about, and shown as a draft: nothing is stored until the
/// draft is applied.
Future<void> importSiteList(BuildContext context, WidgetRef ref) async {
  final l10n = AppLocalizations.of(context);
  final toasts = ref.read(toastQueueProvider.notifier);
  final target = (profileId: ref.read(editedProfileIdProvider));
  final policy = ref.read(editedTrafficPolicyProvider) ?? TrafficPolicy.empty;

  final text = await pickTextFile(
    ref,
    l10n,
    extensions: const ['json', 'txt', 'lst'],
  );
  if (text == null) return;

  // A list carries no direction: it means the way the default does not go.
  final decoded = await readSiteList(text, direction: policy.listedDirection);
  if (!context.mounted) return;
  if (decoded case Failure(:final failure)) {
    toasts.failure(failure, l10n);
    return;
  }

  final read = (decoded as Success<SiteListImport>).value;
  if (read.rules.isEmpty) {
    toasts.error(l10n.splitRulesImportEmpty);
    return;
  }

  final count = read.rules.length;
  final names = read.rules.where((rule) => rule.kind.aboutAName).length;
  final choice = await askImportChoice<bool>(
    context: context,
    title: l10n.splitRulesImportTitle,
    message: l10n.splitRulesImportMessage(count),
    appendLabel: l10n.splitRulesImportAppend,
    replaceLabel: l10n.splitRulesImportReplace,
    notices: [
      if (count > siteListWarnAbove)
        AppBanner(
          kind: AppMessageKind.warning,
          message: l10n.splitRulesImportLarge(count),
        ),
    ],
    // Asked only when the list mixes names and addresses.
    options: [
      if (names > 0 && names < count) ...[
        _kindOption(read.rules, l10n, aboutAName: true, count: names),
        _kindOption(read.rules, l10n, aboutAName: false, count: count - names),
      ],
    ],
  );
  if (choice == null || !context.mounted) return;

  final rules = names > 0 && names < count
      ? [
          for (final rule in read.rules)
            if (choice.chosen.contains(rule.kind.aboutAName)) rule,
        ]
      : read.rules;
  if (read.skipped > 0) toasts.info(l10n.splitRulesSkipped(read.skipped));
  await context.push<void>(
    AppRoutes.ruleDraft,
    extra: (
      edit: RuleImport(
        rules,
        replace: choice.replace,
        into: RuleGroup.named(importGroupName(context, l10n)),
      ),
      target: target,
    ),
  );
}

/// A box for the names or the addresses of [rules], [count] of them, with a few
/// examples. The value is [aboutAName].
ImportOption<bool> _kindOption(
  List<TrafficRule> rules,
  AppLocalizations l10n, {
  required bool aboutAName,
  required int count,
}) {
  final (:examples, :more) = importExamples(
    rules
        .where((rule) => rule.kind.aboutAName == aboutAName)
        .map((rule) => rule.displayValue),
    count: count,
  );
  return ImportOption(
    value: aboutAName,
    label: aboutAName
        ? l10n.importSectionNames(count)
        : l10n.importSectionAddresses(count),
    examples: examples,
    more: more,
  );
}

/// Dated to the minute: two imports on one day are told apart.
String importGroupName(BuildContext context, AppLocalizations l10n) =>
    l10n.importGroupName(
      DateFormat.yMMMd(Localizations.localeOf(context).toString())
          .add_Hm()
          .format(DateTime.now()),
    );
