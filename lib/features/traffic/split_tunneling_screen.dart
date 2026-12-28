import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/setting_links.dart';
import '../../app/setting_navigation.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../data/platform/host_capabilities.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_even_row.dart';
import '../../shared/widgets/app_expandable_section.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/setting_anchor.dart';
import '../home/connection_providers.dart';
import '../settings/privacy_providers.dart';
import 'session_state_card.dart';
import 'site_split_screen.dart';
import 'split_driver_providers.dart';
import 'stalled_names_providers.dart';
import 'traffic_providers.dart';

/// Only this host's half: the other platform's came with a backup and is never
/// applied here. Without [carriedOut] the list is kept and nothing acts on it.
String _appsSubtitle(
  TrafficPolicy policy,
  AppLocalizations l10n, {
  required bool onDesktop,
  required bool carriedOut,
}) {
  final apps = policy.appsFor(onDesktop: onDesktop);
  if (!policy.appsEnabled || apps.isEmpty) return l10n.splitOff;
  if (!carriedOut) return l10n.appSplitNoDriver;
  return policy.appsMode == AppsMode.onlyListed
      ? l10n.appSplitOnlyListedCount(apps.length)
      : l10n.appSplitAllExceptCount(apps.length);
}

class SplitTunnelingScreen extends ConsumerWidget {
  const SplitTunnelingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final policy =
        ref.watch(editedTrafficPolicyProvider) ?? TrafficPolicy.empty;
    final emptiesTunnel = policy.emptiesTunnel(
      onDesktop: ref.watch(onDesktopHostProvider),
    );

    return AppScreen(
      title: l10n.screenSplitTunneling,
      wide: true,
      child: AppSectionColumns.single(
        blocks: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingAnchor(
                link: SettingLink.splitTunnelingEnabled,
                child: _Stage(policy: policy),
              ),
              if (ref.watch(classifyingSessionProvider))
                Padding(
                  padding: EdgeInsets.only(top: context.spacing.sm),
                  child: AppHint(
                    title: l10n.splitClassifierTitle,
                    text: l10n.splitClassifierMessage,
                    rememberAs: 'split-classifier',
                  ),
                ),
            ],
          ),
          _Advanced(policy: policy),
          SessionStateCard(omitsEmptyTunnel: emptiesTunnel),
        ],
      ),
    );
  }
}

/// The lists stay open with the switch off: they are filled before they are
/// turned on.
class _Stage extends ConsumerWidget {
  const _Stage({required this.policy});

  final TrafficPolicy policy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final controller = ref.read(trafficPolicyControllerProvider.notifier);
    final onDesktop = ref.watch(onDesktopHostProvider);
    final router = GoRouter.of(context);
    final driver = onDesktop
        ? ref.watch(splitDriverControllerProvider).value
        : null;

    final sites = AppStageWell(
      icon: AppIcons.site,
      title: l10n.screenSiteSplit,
      detail: sitesSubtitle(policy, l10n),
      onTap: () => router.openSetting(SettingLink.splitTunnelingSites),
    );

    return AppStage(
      title: l10n.splitEnabled,
      status: switch ((policy.rulesEnabled, policy.defaultDirection)) {
        (false, _) => l10n.splitStageOff,
        (true, final direction) when direction.leavesTunnel =>
          l10n.splitStageOnBypass,
        (true, _) => l10n.splitStageOnTunnel,
      },
      tone: policy.rulesEnabled ? AppStatusTone.good : AppStatusTone.neutral,
      value: policy.rulesEnabled,
      onChanged: (value) => controller.setRulesEnabled(enabled: value),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingAnchor(
            link: SettingLink.splitTunnelingDefault,
            child: AppSection(
              label: l10n.splitDefault,
              child: AppChoiceTiles<RuleDirection>(
                flush: true,
                choices: [
                  AppChoice(
                    value: RuleDirection.tunnel,
                    icon: AppIcons.security,
                    title: l10n.splitDefaultTunnel,
                  ),
                  AppChoice(
                    value: RuleDirection.bypass,
                    icon: AppIcons.transport,
                    title: l10n.splitDefaultBypass,
                  ),
                ],
                value: policy.defaultDirection,
                onChanged: (direction) =>
                    controller.setDefaultDirection(direction),
              ),
            ),
          ),
          if (policy.emptiesTunnel(onDesktop: onDesktop)) ...[
            SizedBox(height: spacing.sm),
            _EmptyTunnelWarning(policy: policy, onDesktop: onDesktop),
          ],
          SizedBox(height: spacing.lg),
          AppSection(
            label: l10n.splitSchemeOwnWay,
            child: appSplitSupported
                ? AppEvenRow(
                    children: [
                      sites,
                      AppStageWell(
                        icon: AppIcons.application,
                        title: l10n.screenAppSplit,
                        detail: _appsSubtitle(
                          policy,
                          l10n,
                          onDesktop: onDesktop,
                          carriedOut:
                              !onDesktop ||
                              driver == null ||
                              !driver.confirmed ||
                              driver.installed,
                        ),
                        onTap: () =>
                            router.openSetting(SettingLink.splitTunnelingApps),
                      ),
                    ],
                  )
                : sites,
          ),
          SizedBox(height: spacing.sm),
          AppStageWell(
            icon: AppIcons.splitTunneling,
            title: l10n.screenSelectors,
            detail: switch (policy.selectors.length) {
              0 => l10n.selectorNone,
              final count => l10n.selectorsCount(count),
            },
            onTap: () =>
                router.openSetting(SettingLink.splitTunnelingSelectors),
          ),
          if (appSplitSupported) ...[
            SizedBox(height: spacing.sm),
            AppStageWell(
              icon: AppIcons.appBlock,
              title: l10n.screenAppBlock,
              detail: switch (policy
                  .blockedAppsFor(onDesktop: onDesktop)
                  .length) {
                0 => l10n.selectorNone,
                final count => l10n.appBlockCount(count),
              },
              onTap: () =>
                  router.openSetting(SettingLink.splitTunnelingBlockedApps),
            ),
          ],
        ],
      ),
    );
  }
}

/// The fix sends the rest into the tunnel: a rule pointing there is a choice
/// of sites only the person can make.
class _EmptyTunnelWarning extends ConsumerWidget {
  const _EmptyTunnelWarning({required this.policy, required this.onDesktop});

  final TrafficPolicy policy;
  final bool onDesktop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return AppBanner(
      kind: AppMessageKind.warning,
      title: l10n.sessionStateTunnelEmpty,
      message: policy.appsOnlyListed(onDesktop: onDesktop)
          ? l10n.sessionStateTunnelEmptyAppsMessage
          : l10n.sessionStateTunnelEmptyMessage,
      action: AppButton(
        label: l10n.splitSendRestThroughTunnel,
        onPressed: () => ref
            .read(trafficPolicyControllerProvider.notifier)
            .setDefaultDirection(RuleDirection.tunnel),
      ),
    );
  }
}

/// Settled once and left: what a rule is matched against, and STUN.
class _Advanced extends ConsumerStatefulWidget {
  const _Advanced({required this.policy});

  final TrafficPolicy policy;

  @override
  ConsumerState<_Advanced> createState() => _AdvancedState();
}

class _AdvancedState extends ConsumerState<_Advanced> {
  late bool _expanded =
      SettingTarget.inside(context, SettingLink.splitTunnelingStrategy) ||
      SettingTarget.inside(context, SettingLink.splitTunnelingStunInTunnel) ||
      SettingTarget.inside(context, SettingLink.splitTunnelingStalled);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final policy = widget.policy;
    final controller = ref.read(trafficPolicyControllerProvider.notifier);
    final strategy = policy.domainStrategy ?? DomainStrategy.asIs;

    return AppExpandableSection(
      id: 'advanced',
      icon: AppIcons.overflow,
      title: l10n.commonAdvanced,
      subtitle: strategy == DomainStrategy.asIs
          ? l10n.splitStrategyName
          : l10n.splitStrategyAddress,
      expanded: _expanded,
      onToggle: (_) => setState(() => _expanded = !_expanded),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingAnchor(
            link: SettingLink.splitTunnelingStrategy,
            child: AppSection(
              label: l10n.splitStrategy,
              child: AppChoiceTiles<DomainStrategy>(
                flush: true,
                choices: [
                  AppChoice(
                    value: DomainStrategy.asIs,
                    title: l10n.splitStrategyName,
                    icon: AppIcons.splitStrategyName,
                    description: l10n.splitStrategyNameMessage,
                  ),
                  AppChoice(
                    value: DomainStrategy.ipIfNonMatch,
                    title: l10n.splitStrategyAddress,
                    icon: AppIcons.splitStrategyAddress,
                    description: l10n.splitStrategyAddressMessage,
                  ),
                ],
                value: strategy,
                onChanged: controller.setDomainStrategy,
              ),
            ),
          ),
          if (!ref.watch(onDesktopHostProvider)) ...[
            SizedBox(height: context.spacing.lg),
            SettingAnchor(
              link: SettingLink.splitTunnelingStunInTunnel,
              child: AppCard(
                padding: EdgeInsets.zero,
                child: AppSwitchTile(
                  title: l10n.splitStunInTunnel,
                  icon: AppIcons.webRtc,
                  subtitle: l10n.splitStunInTunnelMessage,
                  value: policy.stunInTunnel,
                  onChanged: (value) =>
                      controller.setStunInTunnel(enabled: value),
                ),
              ),
            ),
            SizedBox(height: context.spacing.lg),
            const SettingAnchor(
              link: SettingLink.splitTunnelingStalled,
              child: _Stalled(),
            ),
          ],
        ],
      ),
    );
  }
}

/// The switch, and while the session holds moved sites, the way to them.
class _Stalled extends ConsumerWidget {
  const _Stalled();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final moved = ref.watch(stalledNamesProvider).length;
    return AppCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppSwitchTile(
            title: l10n.splitStalled,
            icon: AppIcons.site,
            subtitle: l10n.splitStalledMessage,
            value: ref.watch(
              activeTrafficPolicyProvider.select((it) => it.stalledToTunnel),
            ),
            onChanged: (enabled) => unawaited(
              ref
                  .read(trafficPolicyControllerProvider.notifier)
                  .setStalledToTunnel(enabled: enabled),
            ),
          ),
          if (moved > 0)
            AppListTile(
              title: l10n.splitStalledCount(moved),
              onTap: () => unawaited(
                showAppSheet<void>(
                  context: context,
                  title: l10n.splitStalled,
                  icon: AppIcons.site,
                  builder: (context) => const _StalledSheet(),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _StalledSheet extends ConsumerWidget {
  const _StalledSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final name in ref.watch(stalledNamesProvider))
          AppListTile(
            key: ValueKey(name),
            title: name,
            titlePrivacy: PrivacyCategory.rules,
            trailing: AppIconButton(
              icon: AppIcons.delete,
              tooltip: l10n.commonDelete,
              compact: true,
              onPressed: () => unawaited(forgetStalledName(ref, name)),
            ),
          ),
      ],
    );
  }
}
