import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../data/traffic/rule_translation.dart';
import '../../domain/settings/settings_profile.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_pressable.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/private_text.dart';
import '../traffic/rule_labels.dart';
import '../traffic/rule_list_providers.dart';
import '../traffic/traffic_providers.dart';
import 'dns_record_sheet.dart';
import 'dns_records_providers.dart';
import 'privacy_providers.dart';
import 'settings_profiles_providers.dart';

/// The names the session answers itself, each with what overrules it or what
/// it overrules.
class DnsRecordsSection extends ConsumerWidget {
  const DnsRecordsSection({required this.records, super.key});

  final List<DnsRecord> records;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    if (records.isEmpty) {
      return AppSection(
        label: l10n.dnsRecordsTitle,
        child: AppHint(
          title: l10n.dnsRecordsEmpty,
          text: l10n.dnsRecordsMessage,
        ),
      );
    }

    final idle = ref.watch(dnsRecordsIdleNowProvider);
    final profile = ref.watch(editedSettingsProfileProvider);
    final policy = ref.watch(dnsRecordsRulesProvider);
    final lists = ref.watch(ruleListLookupProvider);
    return AppSection(
      label: l10n.dnsRecordsTitle,
      footnote: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (profile != null && profile.owns(ProfileSection.dns))
            AppHint(
              title: l10n.dnsRecordsProfileNote(
                PrivateText.textOf(
                  ref,
                  profile.name,
                  settingsProfileNamePrivacy,
                ),
              ),
            ),
          AppHint(
            title: l10n.dnsRecordsDohNote,
            text: l10n.dnsRecordsDohNoteMessage,
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          AppCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (final record in records)
                  _DnsRecordTile(
                    key: ValueKey(record.name),
                    record: record,
                    refusing: record.enabled
                        ? _refusing(policy, record.name, lists)
                        : null,
                    outranked: record.enabled && idle == null
                        ? _outranked(policy, record.name)
                        : null,
                  ),
              ],
            ),
          ),
          if (idle != null) ...[
            SizedBox(height: context.spacing.md),
            AppBanner(
              kind: AppMessageKind.warning,
              message: switch (idle) {
                DnsRecordsIdle.engine => l10n.dnsRecordsIdleEngine,
                DnsRecordsIdle.proxy => l10n.dnsRecordsIdleProxy,
                DnsRecordsIdle.systemDns => l10n.dnsRecordsIdleSystemDns,
                DnsRecordsIdle.service => l10n.dnsRecordsIdleService,
              },
            ),
          ],
        ],
      ),
    );
  }

  /// The rule that sends [name] nowhere, as a ban outranks any answer.
  static _RuleTitle? _refusing(
    TrafficPolicy policy,
    String name,
    RuleListLookup lists,
  ) => switch (ruleOfName(policy, name, lists: lists)) {
    final rule? when rule.direction == RuleDirection.block => (
      kind: rule.kind,
      value: rule.kind == RuleKind.list
          ? policy.groupOf(rule.groupId)?.name
          : rule.displayValue,
    ),
    _ => null,
  };

  /// The resolver rule that would have answered for [name].
  static _RuleTitle? _outranked(TrafficPolicy policy, String name) =>
      switch (resolverRuleOf(policy.activeResolverRules, name)) {
        final rule? => (kind: rule.kind, value: rule.displayValue),
        null => null,
      };
}

typedef _RuleTitle = ({RuleKind kind, String? value});

class _DnsRecordTile extends ConsumerWidget {
  const _DnsRecordTile({
    required this.record,
    required this.refusing,
    required this.outranked,
    super.key,
  });

  final DnsRecord record;
  final _RuleTitle? refusing;
  final _RuleTitle? outranked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final typography = context.typography;
    final name = PrivateText.textOf(
      ref,
      record.displayName,
      PrivacyCategory.rules,
    );
    String titleOf(_RuleTitle rule) => PrivateText.textOf(ref, switch (rule) {
      (kind: RuleKind.zone, :final value?) => '*.$value',
      (kind: _, :final value?) => value,
      (:final kind, value: null) => ruleKindLabel(kind, l10n),
    }, PrivacyCategory.rules);
    final missing = [
      if (record.ipv4 == null) 'A',
      if (record.ipv6 == null) 'AAAA',
    ].firstOrNull;
    final quiet = typography.label.copyWith(color: colors.textMuted);

    return AppPressable(
      onTap: () => unawaited(showDnsRecordSheet(context, ref, record: record)),
      child: Padding(
        padding: EdgeInsetsDirectional.fromSTEB(
          spacing.lg,
          spacing.md,
          spacing.lg,
          spacing.md,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  PrivateText(
                    record.displayName,
                    category: PrivacyCategory.rules,
                    style: typography.body.copyWith(color: colors.textPrimary),
                    revealable: false,
                  ),
                  // An IPv6 address turns around in a right-to-left line.
                  Directionality(
                    textDirection: TextDirection.ltr,
                    child: PrivateText(
                      record.addresses.join(' · '),
                      category: PrivacyCategory.addresses,
                      style: typography.mono.copyWith(color: colors.textMuted),
                      revealable: false,
                    ),
                  ),
                  if (refusing case final rule?)
                    Text(
                      l10n.dnsRecordRefused(titleOf(rule)),
                      style: quiet.copyWith(color: colors.warning),
                    )
                  else ...[
                    if (missing != null)
                      Text(l10n.dnsRecordEmptyFamily(missing), style: quiet),
                    if (outranked case final rule?)
                      Text(
                        l10n.dnsRecordBeatsResolver(titleOf(rule)),
                        style: quiet,
                      ),
                  ],
                ],
              ),
            ),
            SizedBox(width: spacing.sm),
            AppSwitch(
              label: name,
              value: record.enabled,
              onChanged: (enabled) =>
                  unawaited(_toggle(ref, l10n, enabled: enabled)),
            ),
            SizedBox(width: spacing.sm),
            AppIconButton(
              icon: AppIcons.delete,
              danger: true,
              compact: true,
              tooltip: l10n.commonDelete,
              onPressed: () => unawaited(_remove(ref, l10n)),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _toggle(
    WidgetRef ref,
    AppLocalizations l10n, {
    required bool enabled,
  }) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    if (await ref
            .read(trafficPolicyControllerProvider.notifier)
            .toggleDnsRecord(record.name, enabled: enabled)
        case Failure(:final failure)) {
      toasts.failure(failure, l10n);
    }
  }

  Future<void> _remove(WidgetRef ref, AppLocalizations l10n) async {
    final controller = ref.read(trafficPolicyControllerProvider.notifier);
    final toasts = ref.read(toastQueueProvider.notifier);
    final Undoable<DnsRecord> removed;
    switch (await controller.removeDnsRecord(record)) {
      case Failure(:final failure):
        toasts.failure(failure, l10n);
        return;
      case Success(:final value):
        removed = value;
    }
    Future<void> restore() async {
      if (await controller.putBackDnsRecord(removed) case Failure(
        :final failure,
      )) {
        toasts.failure(failure, l10n);
      }
    }

    toasts.undoable(
      l10n.dnsRecordRemoved,
      description: record.displayName,
      descriptionPrivacy: PrivacyCategory.rules,
      undoLabel: l10n.commonUndo,
      onUndo: () => unawaited(restore()),
    );
  }
}
