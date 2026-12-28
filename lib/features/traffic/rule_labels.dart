import 'dart:isolate';

import '../../core/result.dart';
import '../../data/traffic/rule_source_fetcher.dart';
import '../../data/traffic/site_list_codec.dart';
import '../../data/traffic/source_lists.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../l10n/app_localizations.dart';
import 'sites_providers.dart';

String ruleKindLabel(RuleKind kind, AppLocalizations l10n) => switch (kind) {
  RuleKind.ip => l10n.ruleKindIp,
  RuleKind.domain => l10n.ruleKindDomain,
  RuleKind.zone => l10n.ruleKindZone,
  RuleKind.regex => l10n.ruleKindRegex,
  RuleKind.geoip => l10n.ruleKindGeoip,
  RuleKind.geosite => l10n.ruleKindGeosite,
  RuleKind.list => l10n.ruleKindList,
};

/// Alone it is the field's placeholder: the row picked to get there already
/// says the rest.
String ruleKindExample(RuleKind kind, AppLocalizations l10n) => switch (kind) {
  RuleKind.ip => l10n.ruleKindIpExample,
  RuleKind.domain => l10n.ruleKindDomainExample,
  RuleKind.zone => l10n.ruleKindZoneExample,
  RuleKind.regex => l10n.ruleKindRegexExample,
  RuleKind.geoip => l10n.ruleKindGeoipExample,
  // The editor never offers a list, see [RuleKind.typedByHand].
  RuleKind.geosite || RuleKind.list => l10n.ruleKindGeositeExample,
};

String ruleKindHint(RuleKind kind, AppLocalizations l10n) =>
    '${ruleKindExample(kind, l10n)} • ${_ruleKindNote(kind, l10n)}';

String _ruleKindNote(RuleKind kind, AppLocalizations l10n) => switch (kind) {
  RuleKind.ip => l10n.ruleKindIpNote,
  RuleKind.domain => l10n.ruleKindDomainNote,
  RuleKind.zone => l10n.ruleKindZoneNote,
  RuleKind.regex => l10n.ruleKindRegexNote,
  RuleKind.geoip => l10n.ruleKindGeoipNote,
  RuleKind.geosite || RuleKind.list => l10n.ruleKindGeositeNote,
};

String ruleDirectionLabel(RuleDirection direction, AppLocalizations l10n) =>
    switch (direction) {
      RuleDirection.tunnel => l10n.ruleDirectionTunnel,
      RuleDirection.bypass => l10n.ruleDirectionBypass,
      RuleDirection.bypassDpi => l10n.ruleDirectionBypassDpi,
      RuleDirection.block => l10n.ruleDirectionBlock,
    };

String appsModeLabel(AppsMode mode, AppLocalizations l10n) =>
    mode == AppsMode.onlyListed
    ? l10n.appSplitOnlyListed
    : l10n.appSplitAllExcept;

String ruleUnsupportedLabel(
  RuleUnsupportedReason reason,
  AppLocalizations l10n,
) => switch (reason) {
  RuleUnsupportedReason.namesNotRoutable => l10n.ruleUnsupportedNames,
  RuleUnsupportedReason.listsNotKept => l10n.ruleUnsupportedLists,
  RuleUnsupportedReason.setsNotMatched => l10n.ruleUnsupportedSets,
  RuleUnsupportedReason.namesOnSystemDns => l10n.ruleUnsupportedSystemDns,
  RuleUnsupportedReason.flowNotRoutable => l10n.ruleUnsupportedFlow,
  RuleUnsupportedReason.flowSwitchedOff => l10n.ruleUnsupportedFlowOff,
};

String ruleIdleLabel(RuleIdle reason, AppLocalizations l10n) =>
    switch (reason) {
      RuleIdle.namesNotRoutable => l10n.ruleUnsupportedNames,
      RuleIdle.setsNotMatched => l10n.ruleUnsupportedSets,
      RuleIdle.namesOnSystemDns => l10n.ruleUnsupportedSystemDns,
      RuleIdle.flowNotRoutable => l10n.ruleUnsupportedFlow,
      RuleIdle.flowSwitchedOff => l10n.ruleUnsupportedFlowOff,
      RuleIdle.listsNotKept => l10n.ruleUnsupportedLists,
      RuleIdle.overridden => l10n.keyRuleOverridden,
      RuleIdle.tablesMissing => l10n.geoTablesNeeded,
      RuleIdle.setUnknown => l10n.ruleSetUnknown,
      RuleIdle.switchedOff => l10n.splitIdleSwitchedOff,
    };

/// [bypass] false names the fourth direction as the second, which is what it
/// acts as without the DPI bypass.
String ruleSubtitle(
  TrafficRule rule,
  RuleUnsupportedReason? unsupported,
  AppLocalizations l10n, {
  required bool bypass,
}) => unsupported == null
    ? [
        ruleKindLabel(rule.kind, l10n),
        ?rule.flow?.label,
        ruleDirectionLabel(
          rule.direction.withoutTheBypass(enabled: bypass),
          l10n,
        ),
      ].join(' · ')
    : ruleUnsupportedLabel(unsupported, l10n);

String regexProblemLabel(RegexProblem problem, AppLocalizations l10n) =>
    switch (problem) {
      RegexProblem.tooLong => l10n.ruleRegexTooLong(regexRuleMaxLength),
      RegexProblem.syntax => l10n.ruleRegexSyntax,
      RegexProblem.unsupported => l10n.ruleRegexUnsupported,
    };

String sourceScheduleLabel(
  RuleSourceSchedule schedule,
  AppLocalizations l10n,
) => switch (schedule) {
  RuleSourceSchedule.daily => l10n.splitSourceScheduleDaily,
  RuleSourceSchedule.weekly => l10n.splitSourceScheduleWeekly,
  RuleSourceSchedule.manual => l10n.splitSourceScheduleManual,
};

String sourceFailureLabel(RuleSourceFailure failure, AppLocalizations l10n) =>
    switch (failure) {
      RuleSourceFailure.unreachable => l10n.splitSourceFailureUnreachable,
      RuleSourceFailure.refused => l10n.splitSourceFailureRefused,
      RuleSourceFailure.tooLarge => l10n.splitSourceFailureTooLarge,
      RuleSourceFailure.unreadable => l10n.splitSourceFailureUnreadable,
      RuleSourceFailure.notConnected => l10n.splitSourceFailureNotConnected,
    };

/// Two lines: the per-kind breakdown shows a list misread as the wrong format,
/// which comes back as one kind and a pile of skipped lines.
({String summary, String kinds}) siteListSummary(
  SiteListImport read,
  AppLocalizations l10n,
) {
  final counts = <RuleKind, int>{};
  for (final rule in read.rules) {
    counts[rule.kind] = (counts[rule.kind] ?? 0) + 1;
  }
  final summary = read.skipped == 0
      ? l10n.splitRuleCount(read.rules.length)
      : '${l10n.splitRuleCount(read.rules.length)} · '
            '${l10n.splitRulesSkipped(read.skipped)}';
  return (
    summary: summary,
    kinds: [
      for (final kind in RuleKind.values)
        if (counts[kind] case final int count)
          '$count × ${ruleKindLabel(kind, l10n)}',
    ].join(' · '),
  );
}

typedef ListPreview = ({String? summary, String? kinds, String? failure});

/// Stores nothing and answers as the fetch would, so the check never promises
/// what adding the list does not deliver.
Future<ListPreview> previewRuleSource(
  FetchedList fetched, {
  required RuleDirection direction,
  required AppLocalizations l10n,
}) async {
  final body = fetched.body;
  if (body == null) {
    return (
      summary: null,
      kinds: null,
      failure: sourceFailureLabel(
        fetched.failure ?? RuleSourceFailure.unreachable,
        l10n,
      ),
    );
  }

  final read = await Isolate.run(
    () => readSiteList(body, direction: direction),
  );
  final rules = switch (read) {
    Success(:final value) => value,
    Failure() => null,
  };
  if (rules == null || rules.rules.isEmpty) {
    return (
      summary: null,
      kinds: null,
      failure: sourceFailureLabel(RuleSourceFailure.unreadable, l10n),
    );
  }
  if (sourceSizeFailure(rules.rules) case final failure?) {
    return (
      summary: null,
      kinds: null,
      failure: sourceFailureLabel(failure, l10n),
    );
  }

  final summary = siteListSummary(rules, l10n);
  return (summary: summary.summary, kinds: summary.kinds, failure: null);
}
