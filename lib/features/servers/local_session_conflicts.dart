import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../data/traffic/profile_policy.dart';
import '../../data/traffic/rule_translation.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/local_session.dart';
import '../../domain/settings/privacy.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_sheet.dart';
import '../settings/settings_profiles_providers.dart';
import '../settings/settings_providers.dart';
import '../traffic/traffic_providers.dart';

part 'local_session_conflicts.g.dart';

/// The rules a session with no server would be refused for.
@riverpod
List<TrafficRule> localSessionConflicts(Ref ref) {
  final onDesktop = ref.watch(onDesktopHostProvider);
  final routesNames = ref.watch(nameRoutingProvider);
  return rulesNeedingATunnel(
    rulesInEffect(
      ref.watch(serverTrafficPolicyProvider(localSessionId)),
      server: localSessionServer,
      flowConditions: ref.watch(ruleFlowConditionsControllerProvider),
      providerRules: const [],
      onDesktop: onDesktop,
      routesNames: routesNames,
    ).withActingFlows(
      protocol: VpnProtocol.local,
      onDesktop: onDesktop,
      routesNames: routesNames,
    ),
  );
}

Future<void> showLocalSessionConflicts(
  BuildContext context,
  List<TrafficRule> rules,
) => showAppSheet<void>(
  context: context,
  title: AppLocalizations.of(context).localSessionConflictsTitle(rules.length),
  icon: AppIcons.splitTunneling,
  builder: (context) => _Conflicts(rules: rules),
);

class _Conflicts extends ConsumerWidget {
  const _Conflicts({required this.rules});

  /// The rest is seen on the screen of rules.
  static const int _shown = 20;

  final List<TrafficRule> rules;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final style = context.typography.label.copyWith(
      color: context.colors.textSecondary,
    );
    final policy = ref.watch(serverTrafficPolicyProvider(localSessionId));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(l10n.failureConfigRulesNeedTunnel, style: style),
        SizedBox(height: spacing.md),
        for (final rule in rules.take(_shown)) _row(rule, policy, l10n),
        if (rules.length > _shown)
          Text(l10n.importPreviewMore(rules.length - _shown), style: style),
        SizedBox(height: spacing.md),
        AppButton(
          label: l10n.localSessionConflictsOpen,
          icon: AppIcons.splitTunneling,
          expand: true,
          onPressed: () {
            // A session with no server runs by the standard settings.
            ref.read(editedProfileIdProvider.notifier).edit(null);
            final router = GoRouter.of(context);
            Navigator.of(context).pop();
            unawaited(router.push(AppRoutes.siteSplitTunneling));
          },
        ),
      ],
    );
  }

  Widget _row(TrafficRule rule, TrafficPolicy policy, AppLocalizations l10n) {
    final category = policy.groupOf(rule.groupId)?.name;
    // The value of a list is its digest, so the list goes by its category.
    final list = rule.kind == RuleKind.list;
    return AppListTile(
      title: list ? category ?? l10n.ruleKindList : rule.displayValue,
      titlePrivacy: PrivacyCategory.rules,
      subtitle: list ? l10n.ruleKindList : category ?? l10n.splitUngrouped,
      subtitlePrivacy: list || category == null ? null : PrivacyCategory.rules,
      flush: true,
    );
  }
}
