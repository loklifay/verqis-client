import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../app/setting_links.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../data/install/dns_configurator.dart';
import '../../data/install/patches/warp_exit_patch.dart';
import '../../data/tunnel/tunnel_config_codec.dart';
import '../../domain/server/server.dart';
import '../../domain/service/service_container.dart';
import '../../domain/traffic/public_resolvers.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../home/connection_providers.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_status_chain.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/private_text.dart';
import '../../shared/widgets/setting_anchor.dart';
import 'session_settings_note.dart';
import '../servers/servers_providers.dart';
import '../traffic/strict_kill_switch_banner.dart';
import '../traffic/rule_labels.dart';
import '../traffic/traffic_providers.dart';
import 'dns_hosts_sheet.dart';
import 'dns_pair_providers.dart';
import 'dns_pair_scene.dart';
import 'dns_providers.dart';
import 'dns_record_sheet.dart';
import 'dns_records_section.dart';
import 'dns_transport_labels.dart';
import 'dns_transport_trial_sheet.dart';
import 'privacy_providers.dart';
import 'resolver_rule_sheet.dart';
import 'profile_section_gate.dart';
import '../../domain/settings/settings_profile.dart';

class DnsScreen extends ConsumerWidget {
  const DnsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final policy =
        ref.watch(editedTrafficPolicyProvider) ?? TrafficPolicy.empty;
    final pending = ref.watch(
      pendingResolverPairProvider.select((pair) => pair != null),
    );

    return AppScreen(
      title: l10n.screenDns,
      wide: true,
      bottom: pending ? const ResolverPairFoot() : null,
      create: [
        AppMenuItem(
          label: l10n.dnsResolverRuleAdd,
          icon: AppIcons.dns,
          onSelected: () => unawaited(showResolverRuleSheet(context, ref)),
        ),
        AppMenuItem(
          label: l10n.dnsRecordAdd,
          icon: AppIcons.textFields,
          onSelected: () => unawaited(showDnsRecordSheet(context, ref)),
        ),
        AppMenuItem(
          label: l10n.dnsHostsTitle,
          icon: AppIcons.paste,
          onSelected: () => unawaited(showHostsSheet(context)),
        ),
      ],
      child: ProfileSectionFrame(
        section: ProfileSection.dns,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const StrictKillSwitchBanner(),
            AppSectionColumns(
              blocks: [
                AppSectionSpan(
                  child: SettingAnchor(
                    link: SettingLink.dnsInUse,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SessionSettingsNote(
                          padding: EdgeInsets.only(bottom: context.spacing.md),
                        ),
                        _InUse(policy: ref.watch(activeTrafficPolicyProvider)),
                      ],
                    ),
                  ),
                ),
                SettingAnchor(
                  link: SettingLink.dnsAmneziaDns,
                  child: _AmneziaDns(enabled: policy.useAmneziaDns),
                ),
                SettingAnchor(
                  link: SettingLink.dnsResolvers,
                  child: _Resolvers(policy: policy),
                ),
                SettingAnchor(
                  link: SettingLink.dnsTransport,
                  child: _Transport(chosen: policy.dnsTransport),
                ),
                _Routing(
                  policy: policy,
                  desktop: ref.watch(onDesktopHostProvider),
                ),
                SettingAnchor(
                  link: SettingLink.dnsResolverRules,
                  child: _ResolverRules(rules: policy.resolverRules),
                ),
                SettingAnchor(
                  link: SettingLink.dnsRecords,
                  child: DnsRecordsSection(records: policy.dnsRecords),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// What the live session asks apart from what the settings would raise, so a
/// refused live edit, a fallback or a session raised elsewhere never reads as
/// the settings in force.
class _InUse extends ConsumerWidget {
  const _InUse({required this.policy});

  final TrafficPolicy policy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final server = ref.watch(activeServerProvider);
    if (server == null) return const SizedBox.shrink();

    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final (:running, :session, :apart) = ref.watch(resolverInUseProvider);
    final configured = _Configured(
      policy: policy,
      server: server,
      label: switch ((running, apart)) {
        (false, _) => l10n.dnsInUseIdleTitle,
        (true, true) => l10n.dnsInUseNextTitle,
        (true, false) => l10n.dnsInUseTitle,
      },
    );
    if (!apart) return configured;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (session == null)
          Text(
            l10n.dnsInUseSessionUnread,
            style: context.typography.body.copyWith(
              color: context.colors.textMuted,
            ),
          )
        else
          _Session(
            session: session,
            onOtherServer:
                session.serverId != null && session.serverId != server.id,
          ),
        SizedBox(height: spacing.md),
        configured,
      ],
    );
  }
}

/// Read off the config the session carries, or its engine's report. The
/// transport is the one the engine was handed, already dropped to plain where
/// it could not apply.
class _Session extends ConsumerWidget {
  const _Session({required this.session, required this.onOtherServer});

  final SessionResolver session;
  final bool onOtherServer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final onDesktop = ref.watch(onDesktopHostProvider);
    final device = AppStatusStep(
      icon: onDesktop ? AppIcons.deviceComputer : AppIcons.devicePhone,
      title: l10n.dnsChainDevice,
    );
    final caption = onOtherServer
        ? l10n.dnsInUseSessionOtherServer
        : l10n.dnsInUseSession;

    if (session.systemDns) {
      return AppStatusChain(
        label: l10n.dnsInUseTitle,
        steps: [
          device,
          AppStatusStep(
            icon: AppIcons.connection,
            title: l10n.dnsChainNetwork,
            detail: l10n.dnsChainPastTunnel,
            tone: AppStatusTone.warning,
          ),
        ],
        caption: caption,
      );
    }

    final transport = session.transport ?? DnsTransport.plain;
    final effect = ref.watch(sessionDnsTransportEffectProvider);
    return AppStatusChain(
      label: l10n.dnsInUseTitle,
      steps: [
        device,
        AppStatusStep(
          icon: AppIcons.security,
          title: l10n.dnsChainTunnel,
          detail: session.tunnelOnly ? l10n.dnsChainTunnelOnly : null,
          tone: AppStatusTone.good,
        ),
        AppStatusStep(
          icon: AppIcons.dns,
          title: session.address ?? l10n.dnsInUseSessionNoAddress,
          monospace: session.address != null,
          detail: dnsTransportName(l10n, transport),
          tone: switch ((
            transport.isEncrypted,
            effect != null && dnsTransportActs(effect),
          )) {
            (true, true) => AppStatusTone.good,
            (true, false) => AppStatusTone.warning,
            _ => AppStatusTone.neutral,
          },
        ),
      ],
      caption: caption,
    );
  }
}

/// What the settings raise the next session with. Read before every control
/// below: a resolver the key left on the server silently beats the field, so
/// only that address offers to be removed.
class _Configured extends ConsumerWidget {
  const _Configured({
    required this.policy,
    required this.server,
    required this.label,
  });

  final TrafficPolicy policy;
  final Server server;
  final String label;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final onDesktop = ref.watch(onDesktopHostProvider);
    final resolver = effectiveResolver(server, policy);
    final systemDns = systemDnsActs(
      policy.systemDns,
      onDesktop: onDesktop,
      protocol: server.defaultContainer?.container?.protocol,
    );
    final device = AppStatusStep(
      icon: onDesktop ? AppIcons.deviceComputer : AppIcons.devicePhone,
      title: l10n.dnsChainDevice,
    );

    if (systemDns) {
      return AppStatusChain(
        label: label,
        steps: [
          device,
          AppStatusStep(
            icon: AppIcons.connection,
            title: l10n.dnsChainNetwork,
            detail: l10n.dnsChainPastTunnel,
            tone: AppStatusTone.warning,
            onTap: () => SettingAnchor.reveal(SettingLink.dnsSystem),
          ),
        ],
        caption: l10n.dnsInUseSystem,
      );
    }

    final transport = policy.dnsTransport;
    final acts = dnsTransportActs(ref.watch(dnsTransportEffectStateProvider));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppStatusChain(
          label: label,
          steps: [
            device,
            AppStatusStep(
              icon: AppIcons.security,
              title: l10n.dnsChainTunnel,
              detail: policy.tunnelOnlyDns ? l10n.dnsChainTunnelOnly : null,
              tone: AppStatusTone.good,
              onTap: () => SettingAnchor.reveal(SettingLink.dnsTunnelOnly),
            ),
            AppStatusStep(
              icon: AppIcons.dns,
              title: resolver.address,
              monospace: true,
              detail: dnsTransportName(l10n, transport),
              tone: switch ((transport.isEncrypted, acts)) {
                (true, true) => AppStatusTone.good,
                (true, false) => AppStatusTone.warning,
                _ => AppStatusTone.neutral,
              },
              onTap: () => SettingAnchor.reveal(switch (resolver.source) {
                ResolverSource.amneziaDns => SettingLink.dnsAmneziaDns,
                ResolverSource.server => SettingLink.dnsInUse,
                ResolverSource.settings ||
                ResolverSource.fallback => SettingLink.dnsResolvers,
              }),
            ),
          ],
          caption: switch (resolver.source) {
            ResolverSource.amneziaDns => l10n.dnsInUseAmnezia,
            ResolverSource.server => l10n.dnsInUseServer,
            ResolverSource.settings => l10n.dnsInUseSettings,
            ResolverSource.fallback => l10n.dnsInUseFallback,
          },
        ),
        if (resolver.overrulesSettings) ...[
          SizedBox(height: spacing.md),
          AppButton(
            label: l10n.dnsInUseClear,
            variant: AppButtonVariant.tonal,
            expand: true,
            onPressed: () async {
              final toasts = ref.read(toastQueueProvider.notifier);
              switch (await ref
                  .read(dnsControllerProvider.notifier)
                  .clearServerResolver(server.id)) {
                case Failure(:final failure):
                  toasts.failure(failure, l10n);
                case Success():
                  toasts.success(l10n.dnsInUseCleared);
              }
            },
          ),
        ],
      ],
    );
  }
}

/// Choice and consequence together: encryption only hides names from the
/// network the query crosses.
class _Transport extends ConsumerWidget {
  const _Transport({required this.chosen});

  final DnsTransport chosen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final effect = ref.watch(dnsTransportEffectStateProvider);
    final explanation = dnsTransportEffectMessage(l10n, effect);
    final acts = dnsTransportActs(effect);
    final warpPlain =
        chosen.isEncrypted &&
        ref.watch(
          activeServerProvider.select(
            (server) => switch (server?.defaultContainer) {
              final container? => WarpExitPatch.plainDnsNamesOf(
                container,
              ).isNotEmpty,
              null => false,
            },
          ),
        );

    return AppSection(
      label: l10n.dnsTransportTitle,
      footnote: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (explanation != null && acts) AppHint(title: explanation),
          if (chosen.isEncrypted && ref.watch(namesAskedOnTheNetworkProvider))
            AppHint(title: l10n.dnsTransportLocalResolverOpen),
          if (warpPlain) AppHint(title: l10n.dnsTransportWarpPlain),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          AppCard(
            padding: EdgeInsets.zero,
            child: AppChoiceList<DnsTransport>(
              value: chosen,
              choices: [
                for (final transport in DnsTransport.values)
                  AppChoice<DnsTransport>(
                    value: transport,
                    title: dnsTransportName(l10n, transport),
                    caption: dnsTransportCaption(l10n, transport),
                    description: dnsTransportDescription(l10n, transport),
                  ),
              ],
              onChanged: (transport) => unawaited(
                ref
                    .read(trafficPolicyControllerProvider.notifier)
                    .setDnsTransport(transport),
              ),
            ),
          ),
          if (explanation != null && !acts) ...[
            SizedBox(height: context.spacing.md),
            AppBanner(kind: AppMessageKind.warning, message: explanation),
          ],
          SizedBox(height: context.spacing.md),
          AppButton(
            label: l10n.dnsTransportTry,
            variant: AppButtonVariant.tonal,
            expand: true,
            onPressed: () =>
                unawaited(showTransportTrialSheet(context, chosen: chosen)),
          ),
        ],
      ),
    );
  }
}

/// Where the queries go: in the tunnel only, to the network's resolvers, which
/// is the desktop's alone, or for names past the tunnel to the network.
class _Routing extends ConsumerWidget {
  const _Routing({required this.policy, required this.desktop});

  final TrafficPolicy policy;
  final bool desktop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final controller = ref.read(trafficPolicyControllerProvider.notifier);
    // Kept visible while overruled, so the stored choice comes back with it.
    final overruled = policy.tunnelOnlyDns;
    final server = ref.watch(activeServerProvider);
    final warnsOfNetwork = server == null
        ? desktop && policy.systemDns
        : systemDnsActs(
            policy.systemDns,
            onDesktop: desktop,
            protocol: server.defaultContainer?.container?.protocol,
          );

    return AppSection(
      label: l10n.dnsRoutingSection,
      footnote: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          AppHint(
            title: l10n.dnsTunnelOnlyNote,
            text: l10n.dnsTunnelOnlyNoteMessage,
          ),
          AppHint(title: l10n.dnsNetworkNoteMessage, text: l10n.dnsNetworkNote),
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
                SettingAnchor(
                  link: SettingLink.dnsTunnelOnly,
                  child: AppSwitchTile(
                    title: l10n.dnsTunnelOnly,
                    icon: AppIcons.tunnelOnlyDns,
                    value: policy.tunnelOnlyDns,
                    onChanged: (value) =>
                        unawaited(controller.setTunnelOnlyDns(enabled: value)),
                  ),
                ),
                if (desktop)
                  SettingAnchor(
                    link: SettingLink.dnsSystem,
                    child: AppSwitchTile(
                      title: l10n.dnsSystemTitle,
                      icon: AppIcons.transportWifi,
                      subtitle: l10n.dnsSystemMessage,
                      value: policy.systemDns,
                      onChanged: (value) =>
                          unawaited(controller.setSystemDns(enabled: value)),
                    ),
                  ),
                SettingAnchor(
                  link: SettingLink.dnsLocalResolver,
                  child: AppSwitchTile(
                    title: l10n.dnsLocalResolver,
                    icon: AppIcons.namesOnNetwork,
                    subtitle: overruled
                        ? l10n.dnsLocalResolverOverruled
                        : l10n.dnsLocalResolverMessage,
                    value: policy.resolveBypassLocally && !overruled,
                    onChanged: overruled
                        ? null
                        : (value) => unawaited(
                            controller.setResolveBypassLocally(enabled: value),
                          ),
                  ),
                ),
              ],
            ),
          ),
          // The leak is the price of the mode, not a passing notice.
          if (warnsOfNetwork) ...[
            SizedBox(height: context.spacing.md),
            AppBanner(
              kind: AppMessageKind.warning,
              message: l10n.dnsSystemWarning,
            ),
          ],
        ],
      ),
    );
  }
}

/// The switch is everybody's. The line under it says what the active server
/// has, so a server without the resolver never reads as the switch failing.
class _AmneziaDns extends ConsumerWidget {
  const _AmneziaDns({required this.enabled});

  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final server = ref.watch(activeServerProvider);
    final installed = hasAmneziaDns(server);
    // Unknown on a server nobody scans and the session does not ask about.
    final String? found = switch (server) {
      null => null,
      _ when installed => l10n.dnsUseOwnPresent,
      final server when server.credentials != null => l10n.dnsUseOwnAbsent,
      final server
          when seeksAmneziaDns(
            server,
            ref.watch(activeTrafficPolicyProvider),
            fromSource:
                ref
                    .watch(serversControllerProvider)
                    .value
                    ?.catalog
                    .groupOf(server.id)
                    ?.isManaged ??
                false,
          ) =>
        l10n.dnsUseOwnSought,
      _ => null,
    };

    return AppCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppSwitchTile(
            title: l10n.dnsUseOwn,
            icon: AppIcons.server,
            subtitle: l10n.dnsUseOwnMessage,
            value: enabled,
            onChanged: (value) => unawaited(
              ref
                  .read(trafficPolicyControllerProvider.notifier)
                  .setUseAmneziaDns(enabled: value),
            ),
          ),
          if (server != null && found != null)
            Padding(
              padding: EdgeInsetsDirectional.only(
                start: spacing.lg,
                end: spacing.lg,
                bottom: server.credentials == null ? spacing.lg : spacing.xs,
              ),
              child: AppStatusLine(
                text: found,
                tone: installed ? AppStatusTone.good : AppStatusTone.neutral,
                tapHint: server.credentials != null && installed
                    ? l10n.dnsOpenService
                    : null,
                onTap: server.credentials == null
                    ? null
                    : () => context.push(
                        '${AppRoutes.services}/settings?id=${server.id}'
                        '&service=${ServiceContainer.amneziaDns.name}',
                      ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ResolverRules extends ConsumerWidget {
  const _ResolverRules({required this.rules});

  final List<ResolverRule> rules;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);

    if (rules.isEmpty) {
      return AppSection(
        label: l10n.dnsResolverRulesTitle,
        child: AppHint(
          title: l10n.dnsResolverRulesEmpty,
          text: l10n.dnsResolverRulesMessage,
        ),
      );
    }
    final directed = ref.watch(actingResolverDirectionsProvider);
    return AppSection(
      label: l10n.dnsResolverRulesTitle,
      footnote: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          AppHint(title: l10n.dnsResolverRulesMessage),
          if (rules.any((rule) => rule.enabled && rule.asksNetwork) &&
              ref.watch(networkResolverIdleProvider))
            AppHint(
              title: l10n.dnsResolverRulesIdle,
              text: l10n.dnsResolverRulesIdleMessage,
            ),
        ],
      ),
      child: AppCard(
        padding: EdgeInsets.zero,
        child: Column(
          children: [
            for (final rule in rules)
              _ResolverRuleTile(
                rule: rule,
                pastTunnel: directed.any(
                  (direction) =>
                      direction.kind == rule.kind &&
                      direction.value == rule.value,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ResolverRuleTile extends ConsumerWidget {
  const _ResolverRuleTile({required this.rule, required this.pastTunnel});

  final ResolverRule rule;

  /// Its names go past the tunnel with it, no traffic rule says otherwise.
  final bool pastTunnel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final controller = ref.read(trafficPolicyControllerProvider.notifier);

    final asked = rule.asksNetwork
        ? l10n.dnsResolverRuleNetwork
        : PrivateText.textOf(ref, rule.resolver, PrivacyCategory.addresses);

    return AppListTile(
      title: _title,
      titlePrivacy: PrivacyCategory.rules,
      subtitle: pastTunnel
          ? '$asked · ${ruleDirectionLabel(RuleDirection.bypass, l10n)}'
          : asked,
      onTap: () => unawaited(showResolverRuleSheet(context, ref, rule: rule)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppSwitch(
            label: PrivateText.textOf(ref, _title, PrivacyCategory.rules),
            value: rule.enabled,
            onChanged: (enabled) => unawaited(
              controller.toggleResolverRule(rule, enabled: enabled),
            ),
          ),
          SizedBox(width: context.spacing.sm),
          AppIconButton(
            icon: AppIcons.delete,
            danger: true,
            compact: true,
            tooltip: l10n.commonDelete,
            onPressed: () => unawaited(_remove(ref, l10n)),
          ),
        ],
      ),
    );
  }

  String get _title =>
      rule.kind == RuleKind.zone ? '*.${rule.displayValue}' : rule.displayValue;

  /// Comes back at the end of the list: the most exact match decides, not
  /// the order.
  Future<void> _remove(WidgetRef ref, AppLocalizations l10n) async {
    final controller = ref.read(trafficPolicyControllerProvider.notifier);
    final toasts = ref.read(toastQueueProvider.notifier);
    final Undoable<ResolverRule> removed;
    switch (await controller.removeResolverRule(rule)) {
      case Failure(:final failure):
        toasts.failure(failure, l10n);
        return;
      case Success(:final value):
        removed = value;
    }
    Future<void> restore() async {
      if (await controller.putBackResolverRule(removed) case Failure(
        :final failure,
      )) {
        toasts.failure(failure, l10n);
      }
    }

    toasts.undoable(
      l10n.dnsResolverRuleRemoved,
      description: _title,
      descriptionPrivacy: PrivacyCategory.rules,
      undoLabel: l10n.commonUndo,
      onUndo: () => unawaited(restore()),
    );
  }
}

class _Resolvers extends ConsumerStatefulWidget {
  const _Resolvers({required this.policy});

  final TrafficPolicy policy;

  @override
  ConsumerState<_Resolvers> createState() => _ResolversState();
}

class _ResolversState extends ConsumerState<_Resolvers> {
  late final TextEditingController _primary = TextEditingController(
    text: widget.policy.primaryDns ?? '',
  );
  late final TextEditingController _secondary = TextEditingController(
    text: widget.policy.secondaryDns ?? '',
  );

  @override
  void dispose() {
    _primary.dispose();
    _secondary.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(_Resolvers oldWidget) {
    super.didUpdateWidget(oldWidget);
    final was = oldWidget.policy;
    final now = widget.policy;
    if ((was.primaryDns, was.secondaryDns) ==
        (now.primaryDns, now.secondaryDns)) {
      return;
    }
    if (ref.read(resolverPairDraftProvider) == null) _show(now);
  }

  void _show(TrafficPolicy policy) {
    _primary.text = policy.primaryDns ?? '';
    _secondary.text = policy.secondaryDns ?? '';
  }

  void _draft() => ref
      .read(resolverPairDraftProvider.notifier)
      .type(primary: _primary.text, secondary: _secondary.text);

  static int? _presetOf(String? primary, String? secondary) {
    final index = publicResolvers.indexWhere(
      (resolver) =>
          primary == resolver.primary && secondary == resolver.secondary,
    );
    return index < 0 ? null : index;
  }

  /// The stored pair set by hand, after the presets.
  static final int _own = publicResolvers.length;

  @override
  Widget build(BuildContext context) {
    ref.listen(resolverPairDraftProvider, (_, draft) {
      final stored = ref.read(editedTrafficPolicyProvider);
      if (draft == null && stored != null) _show(stored);
    });
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final policy = widget.policy;
    final timings = ref.watch(resolverTimingsControllerProvider);
    final pending = ref.watch(pendingResolverPairProvider);
    final judged = ref.watch(
      resolverPairDraftProvider.select((draft) => draft?.judged ?? false),
    );
    final own = ownResolverOf(policy);
    // A pair names a preset only when both addresses are its own.
    final chosen = pending == null
        ? _presetOf(policy.primaryDns, policy.secondaryDns) ??
              (own == null ? null : _own)
        : _presetOf(pending.primary, pending.secondary);

    String caption(String primary, String? secondary) =>
        [primary, ?secondary].join(' · ');

    String? figure(String primary) => switch (timings) {
      TimingsMeasured(:final byAddress) => switch (byAddress[primary]) {
        final Duration taken => l10n.dnsMeasureMs(taken.inMilliseconds),
        null when byAddress.containsKey(primary) => l10n.dnsMeasureSilent,
        null => null,
      },
      _ => null,
    };

    String? error({required bool? invalid}) =>
        judged && (invalid ?? false) ? l10n.dnsResolverInvalid : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const ResolverPairScene(),
        AppSection(
          label: l10n.dnsResolversTitle,
          action: AppButton(
            label: l10n.dnsMeasure,
            icon: AppIcons.measure,
            variant: AppButtonVariant.text,
            loading: timings is TimingsRunning,
            onPressed: timings is TimingsRunning
                ? null
                : () => unawaited(
                    ref
                        .read(resolverTimingsControllerProvider.notifier)
                        .measure(),
                  ),
          ),
          footnote: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              AppHint(title: l10n.dnsResolversMessage),
              AppHint(
                title: switch (timings) {
                  TimingsUnavailable() => l10n.dnsMeasureUnavailable,
                  _ => l10n.dnsMeasureMessage,
                },
              ),
            ],
          ),
          child: AppCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppChoiceList<int?>(
                  value: chosen,
                  choices: [
                    for (final (index, resolver) in publicResolvers.indexed)
                      AppChoice<int?>(
                        value: index,
                        title: resolver.name,
                        caption: caption(resolver.primary, resolver.secondary),
                        figure: figure(resolver.primary),
                      ),
                    if (own != null)
                      AppChoice<int?>(
                        value: _own,
                        title: l10n.dnsOwnResolver,
                        caption: caption(own, policy.secondaryDns),
                        figure: figure(own),
                      ),
                  ],
                  onChanged: _choose,
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    spacing.lg,
                    spacing.sm,
                    spacing.lg,
                    spacing.lg,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AppTextField(
                        controller: _primary,
                        header: l10n.dnsPrimary,
                        hint: '1.1.1.1',
                        monospace: true,
                        errorText: error(invalid: pending?.primaryInvalid),
                        onChanged: (_) => _draft(),
                        onSubmitted: (_) => _judge(),
                      ),
                      SizedBox(height: spacing.md),
                      AppTextField(
                        controller: _secondary,
                        header: l10n.dnsSecondary,
                        hint: '1.0.0.1',
                        monospace: true,
                        errorText: error(invalid: pending?.secondaryInvalid),
                        onChanged: (_) => _draft(),
                        onSubmitted: (_) => _judge(),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  void _judge() => ref.read(resolverPairDraftProvider.notifier).judge();

  void _choose(int? index) {
    if (index == null) return;
    if (index == _own) {
      ref.read(resolverPairDraftProvider.notifier).drop();
      return;
    }
    final resolver = publicResolvers[index];
    _primary.text = resolver.primary;
    _secondary.text = resolver.secondary;
    _draft();
  }
}
