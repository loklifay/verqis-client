import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../domain/server/server.dart';
import '../../domain/traffic/provider_rules.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_stage.dart';
import '../traffic/rule_labels.dart';
import '../traffic/rule_preview.dart';
import '../traffic/traffic_providers.dart';
import 'missing_server_screen.dart';
import 'provider_rules_providers.dart';
import 'servers_providers.dart';

/// A subscription's or a server's rule set: the version waiting against the
/// accepted one, or the accepted one alone. Accepting is the only way a version
/// acts.
class ProviderRulesScreen extends ConsumerWidget {
  const ProviderRulesScreen({required this.owner, super.key});

  final RuleSetOwner owner;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final servers = ref.watch(serversControllerProvider).value;
    final known = switch (owner) {
      SubscriptionRuleSet(:final groupId) =>
        servers?.catalog.groupWithId(groupId) != null,
      ServerRuleSet(:final serverId) =>
        servers?.servers.withId(serverId) != null,
    };
    final rules = ref.watch(
      providerRulesControllerProvider.select(
        (state) => state.value?[owner.key],
      ),
    );
    final waiting = rules?.waiting;
    final shown = waiting ?? rules?.accepted;
    final title = switch (owner) {
      SubscriptionRuleSet() => l10n.providerRulesTitle,
      ServerRuleSet() => l10n.managedRulesFromServer,
    };
    if (!known || rules == null || shown == null) {
      return MissingServerScreen(
        title: title,
        icon: switch (owner) {
          SubscriptionRuleSet() => AppIcons.group,
          ServerRuleSet() => AppIcons.splitTunneling,
        },
      );
    }

    final aside = providerRulesSetAside(
      ref.watch(activeTrafficPolicyProvider),
      shown.rules,
    );
    final diff = waiting != null && rules.accepted != null
        ? diffProviderRules(rules.accepted, waiting)
        : null;
    final sections = <({String title, List<TrafficRule> rules})>[
      if (diff != null) ...[
        (title: l10n.providerRulesAdded, rules: diff.added),
        (title: l10n.providerRulesRedirected, rules: diff.redirected),
        (title: l10n.providerRulesRemoved, rules: diff.removed),
      ] else
        for (final direction in const [
          RuleDirection.tunnel,
          RuleDirection.bypass,
          RuleDirection.block,
        ])
          (
            title: ruleDirectionLabel(direction, l10n),
            rules: [
              for (final rule in shown.rules)
                if (rule.direction == direction) rule,
            ],
          ),
    ];
    return AppScreen(
      title: title,
      bottom: waiting == null
          ? null
          : _Answer(
              onAccept: () =>
                  unawaited(_answer(context, ref, waiting, accept: true)),
              onDecline: () =>
                  unawaited(_answer(context, ref, waiting, accept: false)),
            ),
      slivers: [
        SliverToBoxAdapter(
          child: _Intro(
            owner: owner,
            set: shown,
            waiting: waiting != null,
            reordered: switch (rules.accepted) {
              final accepted? when waiting != null => waiting.reordersFrom(
                accepted,
              ),
              _ => false,
            },
          ),
        ),
        for (final section in sections)
          if (section.rules.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: AppSectionHeader(
                title: '${section.title} · ${section.rules.length}',
              ),
            ),
            // A provider's set runs to thousands of rules.
            DecoratedSliver(
              decoration: BoxDecoration(
                color: context.colors.surface,
                borderRadius: context.radii.lgAll,
              ),
              sliver: SliverPadding(
                padding: EdgeInsets.symmetric(vertical: spacing.sm),
                sliver: SliverList.builder(
                  itemCount: section.rules.length,
                  itemBuilder: (context, index) {
                    final rule = section.rules[index];
                    return Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: spacing.lg,
                        vertical: spacing.sm,
                      ),
                      child: RulePreview(
                        rule: rule,
                        note: switch ((aside[rule], diff?.previous[rule])) {
                          _ when shown.absent.contains(rule) =>
                            l10n.providerRulesNotInTable,
                          (ProviderRuleSetAside.deviceRule, _) =>
                            l10n.providerRulesByDevice,
                          (ProviderRuleSetAside.deviceBlock, _) =>
                            l10n.providerRulesUnderBlock,
                          (null, final RuleDirection was)
                              when was != rule.direction =>
                            l10n.providerRulesWas(
                              ruleDirectionLabel(was, l10n),
                            ),
                          _ => null,
                        },
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        SliverToBoxAdapter(child: SizedBox(height: spacing.xl)),
      ],
    );
  }

  /// A version that arrived after [shown] stays on the screen for its own
  /// answer, and the toast says why the screen did not close.
  Future<void> _answer(
    BuildContext context,
    WidgetRef ref,
    ProviderRuleSet shown, {
    required bool accept,
  }) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final rules = ref.read(providerRulesControllerProvider.notifier);
    final answered = await (accept
        ? rules.accept(owner.key, shown)
        : rules.decline(owner.key, shown));
    switch (answered) {
      case Failure(:final failure):
        toasts.failure(failure, l10n);
      case Success(value: false):
        toasts.info(l10n.providerRulesVersionChanged);
      case Success(value: true):
        if (context.mounted) await Navigator.of(context).maybePop();
    }
  }
}

/// The version shown, how many rules it carries and where its countries come
/// from. What it leaves out folds under it.
class _Intro extends StatelessWidget {
  const _Intro({
    required this.owner,
    required this.set,
    required this.waiting,
    required this.reordered,
  });

  final RuleSetOwner owner;
  final ProviderRuleSet set;
  final bool waiting;
  final bool reordered;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppStage(
          title: waiting
              ? l10n.providerRulesStageNew
              : l10n.providerRulesStageInForce,
          status: set.rules.isEmpty
              ? l10n.providerRulesEmpty
              : l10n.providerRulesCount(set.rules.length),
          tone: waiting ? AppStatusTone.neutral : AppStatusTone.good,
          child: set.tables.isEmpty
              ? null
              : AppStageWell(
                  icon: AppIcons.geoTables,
                  title: [
                    for (final table in set.tables)
                      '${table.kind.name} (${table.url.host})',
                  ].join(', '),
                  detail: l10n.providerRulesTables,
                ),
        ),
        SizedBox(height: spacing.sm),
        AppHint(
          title: switch ((owner, waiting)) {
            (SubscriptionRuleSet(), true) => l10n.providerRulesIntroNew,
            (SubscriptionRuleSet(), false) => l10n.providerRulesIntroAccepted,
            (ServerRuleSet(), true) => l10n.managedRulesIntroNew,
            (ServerRuleSet(), false) => l10n.managedRulesIntroAccepted,
          },
        ),
        if (reordered) AppHint(title: l10n.providerRulesReordered),
        if (set.ignored.isNotEmpty)
          AppHint(
            title: l10n.providerRulesIgnoredTitle,
            text: [
              for (final item in ProviderRulesIgnored.values)
                if (set.ignored.contains(item))
                  switch (item) {
                    ProviderRulesIgnored.geoTables =>
                      l10n.providerRulesIgnoredGeo,
                    ProviderRulesIgnored.dns => l10n.providerRulesIgnoredDns,
                    ProviderRulesIgnored.engineSettings =>
                      l10n.providerRulesIgnoredEngine,
                  },
            ].join('\n'),
          ),
      ],
    );
  }
}

class _Answer extends StatelessWidget {
  const _Answer({required this.onAccept, required this.onDecline});

  final VoidCallback onAccept;
  final VoidCallback onDecline;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    return Padding(
      padding: EdgeInsets.only(top: spacing.md),
      child: Row(
        children: [
          Expanded(
            child: AppButton(
              label: l10n.providerRulesDecline,
              variant: AppButtonVariant.tonal,
              expand: true,
              onPressed: onDecline,
            ),
          ),
          SizedBox(width: spacing.sm),
          Expanded(
            child: AppButton(
              label: l10n.providerRulesAccept,
              expand: true,
              onPressed: onAccept,
            ),
          ),
        ],
      ),
    );
  }
}
