import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/text/punycode.dart';
import '../../data/traffic/control_routes.dart';
import '../../data/traffic/rule_list_index.dart';
import '../../domain/settings/privacy.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/private_text.dart';
import '../settings/settings_profiles_providers.dart';
import 'rule_labels.dart';

/// The columns of the table have room for a word.
String controlWayShort(RuleDirection way, AppLocalizations l10n) =>
    switch (way) {
      RuleDirection.tunnel => l10n.appMonitorFilterTunnel,
      RuleDirection.bypass ||
      RuleDirection.bypassDpi => l10n.appMonitorFilterBypassing,
      RuleDirection.block => l10n.ruleDirectionBlock,
    };

String controlDecision(
  ControlVerdict verdict,
  TrafficPolicy policy,
  AppLocalizations l10n,
) => switch (verdict.way) {
  final way? => ruleDecision(
    way,
    rule: verdict.rule,
    entry: verdict.entry,
    policy: policy,
    l10n: l10n,
  ),
  null => l10n.controlNamesUnsettled,
};

/// The way and the rule behind it, a list's entry in place of the list, whose
/// own value is the digest of its file.
String ruleDecision(
  RuleDirection way, {
  required TrafficRule? rule,
  required RuleListEntry? entry,
  required TrafficPolicy policy,
  required AppLocalizations l10n,
}) => [
  ruleDirectionLabel(way, l10n),
  if (rule == null)
    l10n.ruleDraftByDefault
  else if (entry case (:final value, :final zone)) ...[
    '${ruleKindLabel(zone ? RuleKind.zone : RuleKind.domain, l10n)} '
        '${toUnicodeDomain(value)}',
    ?policy.groupOf(rule.groupId)?.name,
  ] else if (rule.kind == RuleKind.list) ...[
    ruleKindLabel(rule.kind, l10n),
    ?policy.groupOf(rule.groupId)?.name,
  ] else
    '${ruleKindLabel(rule.kind, l10n)} ${rule.displayValue}',
].join(' · ');

/// The name of the column of [profileId], covered where profile names are, the
/// standard settings' for null.
String controlColumnName(
  WidgetRef ref,
  String? profileId,
  AppLocalizations l10n,
) => switch (ref
    .watch(settingsProfilesControllerProvider)
    .value
    ?.byId(profileId)) {
  final profile? => PrivateText.textOf(
    ref,
    profile.name,
    settingsProfileNamePrivacy,
  ),
  null => l10n.settingsProfileStandard,
};
