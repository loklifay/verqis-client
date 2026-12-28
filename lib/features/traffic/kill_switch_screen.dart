import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/setting_links.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../core/result.dart';
import '../../data/desktop/service_client.dart';
import '../../data/desktop/service_providers.dart';
import '../../data/platform/platform_providers.dart';
import '../../data/traffic/rule_translation.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_even_row.dart';
import '../../shared/widgets/app_glyph_button.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/setting_anchor.dart';
import 'kill_switch_actions.dart';
import 'kill_switch_in_force.dart';
import 'kill_switch_trial.dart';
import '../home/connection_providers.dart';
import '../settings/proxy_providers.dart';
import 'session_state_card.dart';
import 'split_driver_providers.dart';
import 'traffic_providers.dart';

/// On Android this is the system's always-on VPN setting, which an app cannot
/// install, so the screen says where it lives.
class KillSwitchScreen extends ConsumerWidget {
  const KillSwitchScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;

    // A port session has no tunnel to permit, the service refuses the pair.
    final inProxy = ref.watch(activeProxyProfileProvider).enabled;
    if (!ref.watch(onDesktopHostProvider)) {
      return AppScreen(
        title: l10n.screenKillSwitch,
        child: inProxy
            ? AppBanner(
                kind: AppMessageKind.info,
                message: l10n.killSwitchAbsentInProxy,
              )
            : const _SystemSetting(),
      );
    }

    final policy =
        ref.watch(editedTrafficPolicyProvider) ?? TrafficPolicy.empty;
    final strict = policy.killSwitch == KillSwitchMode.strict;

    return AppScreen(
      title: l10n.screenKillSwitch,
      wide: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (inProxy) ...[
            AppBanner(
              kind: AppMessageKind.warning,
              message: l10n.killSwitchAbsentInProxy,
            ),
            SizedBox(height: spacing.lg),
          ],
          if (ref.watch(desktopServiceStatusProvider).value !=
              ServiceStatus.ready) ...[
            AppBanner(
              kind: AppMessageKind.warning,
              message: l10n.killSwitchNeedsService,
            ),
            SizedBox(height: spacing.lg),
          ],
          AppSectionColumns.single(
            blocks: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _ModeStage(
                    mode: policy.killSwitch,
                    trial:
                        ref.watch(killSwitchTrialEndControllerProvider) != null,
                    onChanged: (mode) =>
                        chooseKillSwitchMode(context, ref, mode),
                  ),
                  const KillSwitchTrial(),
                  _ModeNotes(policy: policy),
                ],
              ),
              AppReveal(child: strict ? _StrictAnswers(policy: policy) : null),
              SettingAnchor(
                link: SettingLink.killSwitchInvisible,
                child: _Invisibility(enabled: policy.invisibleOnLan),
              ),
              const SessionStateCard(),
              SettingAnchor(
                link: SettingLink.killSwitchDnsExceptions,
                child: AppSection(
                  label: l10n.killSwitchDnsExceptions,
                  child: _Resolvers(servers: policy.allowedDnsServers),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

void _write(
  WidgetRef ref,
  AppLocalizations l10n,
  Future<Result<void>> Function(TrafficPolicyController policies) write,
) {
  final toasts = ref.read(toastQueueProvider.notifier);
  unawaited(
    write(ref.read(trafficPolicyControllerProvider.notifier)).then((result) {
      if (result case Failure(:final failure)) toasts.failure(failure, l10n);
    }),
  );
}

/// The mode, and what it does before a connection and when one drops.
class _ModeStage extends ConsumerWidget {
  const _ModeStage({
    required this.mode,
    required this.trial,
    required this.onChanged,
  });

  final KillSwitchMode mode;

  /// The service tries the strict mode over the one stored.
  final bool trial;
  final ValueChanged<KillSwitchMode> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final acting = trial ? KillSwitchMode.strict : mode;
    final strict = acting == KillSwitchMode.strict;
    final state = killSwitchInForce(ref);
    final tone =
        trial || state == KillSwitchState.off && acting != KillSwitchMode.off
        ? AppStatusTone.warning
        : killSwitchKind(
            state,
            ref.watch(killSwitchShortfallControllerProvider),
          ).tone;
    final (:before, :onDrop) = _gatesUnder(state, strict: strict);

    return AppStage(
      title: l10n.killSwitchStageTitle,
      status: switch (state) {
        null => l10n.killSwitchUnknownTitle,
        KillSwitchState.off => l10n.killSwitchStatusOff,
        KillSwitchState.blocking || KillSwitchState.tunnel =>
          strict ? l10n.killSwitchStatusStrict : l10n.killSwitchStatusSoft,
        KillSwitchState.waiting =>
          strict
              ? l10n.sessionStateKillSwitchWaiting
              : l10n.killSwitchStatusSoft,
        KillSwitchState.failed => l10n.sessionStateKillSwitchFailed,
        KillSwitchState.orphaned => l10n.sessionStateKillSwitchOrphaned,
        KillSwitchState.kept => l10n.sessionStateKillSwitchKept,
        KillSwitchState.switchedOff => l10n.sessionStateKillSwitchSwitchedOff,
      },
      tone: tone,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppChoiceTiles<KillSwitchMode>(
            flush: true,
            choices: [
              AppChoice(
                value: KillSwitchMode.strict,
                title: l10n.killSwitchStrict,
                icon: AppIcons.protocol,
                description: l10n.killSwitchStrictMessage,
              ),
              AppChoice(
                value: KillSwitchMode.soft,
                title: l10n.killSwitchSoft,
                icon: AppIcons.security,
                description: l10n.killSwitchSoftMessage,
              ),
              AppChoice(
                value: KillSwitchMode.off,
                title: l10n.killSwitchOff,
                icon: AppIcons.killSwitch,
              ),
            ],
            value: mode,
            onChanged: onChanged,
          ),
          SizedBox(height: context.spacing.md),
          AppEvenRow(
            children: [
              _NetworkWell(
                title: l10n.killSwitchBeforeConnecting,
                gate: before,
                tone: tone,
              ),
              _NetworkWell(
                title: l10n.killSwitchOnDrop,
                gate: onDrop,
                tone: tone,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

enum _Gate { open, closed, unconfirmed }

({_Gate before, _Gate onDrop}) _gatesUnder(
  KillSwitchState? state, {
  required bool strict,
}) => switch (state) {
  null => (before: _Gate.unconfirmed, onDrop: _Gate.unconfirmed),
  KillSwitchState.off ||
  KillSwitchState.failed ||
  KillSwitchState.switchedOff => (before: _Gate.open, onDrop: _Gate.open),
  KillSwitchState.orphaned ||
  KillSwitchState.kept => (before: _Gate.closed, onDrop: _Gate.closed),
  KillSwitchState.blocking || KillSwitchState.tunnel => (
    before: strict ? _Gate.closed : _Gate.open,
    onDrop: _Gate.closed,
  ),
  KillSwitchState.waiting => (
    before: strict ? _Gate.unconfirmed : _Gate.open,
    onDrop: strict ? _Gate.unconfirmed : _Gate.closed,
  ),
};

class _NetworkWell extends StatelessWidget {
  const _NetworkWell({
    required this.title,
    required this.gate,
    required this.tone,
  });

  final String title;
  final _Gate gate;

  /// Of the protection as a whole, an open network is never good.
  final AppStatusTone tone;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AppStageWell(
      icon: gate == _Gate.closed
          ? AppIcons.networkClosed
          : AppIcons.networkOpen,
      title: title,
      detail: switch (gate) {
        _Gate.open => l10n.killSwitchNetworkOpen,
        _Gate.closed => l10n.killSwitchNetworkClosed,
        _Gate.unconfirmed => l10n.killSwitchNetworkUnconfirmed,
      },
      tone: gate == _Gate.open && tone == AppStatusTone.good
          ? AppStatusTone.neutral
          : tone,
      leads: false,
    );
  }
}

/// What the chosen mode leaves out, under the stage it qualifies.
class _ModeNotes extends ConsumerWidget {
  const _ModeNotes({required this.policy});

  final TrafficPolicy policy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    // The driver status is a service call, made only where it matters.
    final onlyChosenApps =
        policy.appsOnlyListed(onDesktop: true) &&
        programsDecide(
          policy,
          onDesktop: true,
          appEngineReady:
              ref.watch(splitDriverControllerProvider).value?.ready ?? false,
        );
    // With IPv6 outside the tunnel the mode lets that family out.
    final ipv6Bypass = ref.watch(ipv6LeavesTheTunnelProvider);

    return Padding(
      padding: EdgeInsets.only(top: context.spacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (onlyChosenApps) AppHint(title: l10n.killSwitchOnlyChosenApps),
          if (ipv6Bypass)
            AppHint(
              title: l10n.killSwitchIpv6BypassTitle,
              text: l10n.killSwitchIpv6BypassMessage,
              rememberAs: 'kill-switch-ipv6-bypass',
            ),
          // Strict filters outlive the service, so the way to remove them is shown.
          AppReveal(
            child: policy.killSwitch == KillSwitchMode.strict
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AppHint(
                        title: l10n.killSwitchPersistentTitle,
                        text: l10n.killSwitchPersistentMessage,
                        rememberAs: 'kill-switch-persistent',
                      ),
                      AppHint(
                        title: l10n.killSwitchStrictExemptTitle,
                        text: l10n.killSwitchStrictExemptMessage,
                        rememberAs: 'kill-switch-strict-exempt',
                      ),
                    ],
                  )
                : null,
          ),
        ],
      ),
    );
  }
}

/// Strict mode only: the soft one installs nothing while no tunnel is up.
class _StrictAnswers extends ConsumerWidget {
  const _StrictAnswers({required this.policy});

  final TrafficPolicy policy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _NetworkChoice(
          title: l10n.killSwitchPauseTitle,
          hint: l10n.killSwitchPauseMessage,
          opens: policy.pauseLeavesNetworkOpen,
          onChanged: (value) => _write(
            ref,
            l10n,
            (policies) => policies.setPauseOpensNetwork(opens: value),
          ),
        ),
        SizedBox(height: context.spacing.lg),
        _NetworkChoice(
          title: l10n.killSwitchExhaustionTitle,
          hint: l10n.killSwitchExhaustionMessage,
          opens: policy.exhaustionOpensNetwork,
          onChanged: (value) => _write(
            ref,
            l10n,
            (policies) => policies.setExhaustionOpensNetwork(opens: value),
          ),
        ),
      ],
    );
  }
}

class _NetworkChoice extends StatelessWidget {
  const _NetworkChoice({
    required this.title,
    required this.hint,
    required this.opens,
    required this.onChanged,
  });

  final String title;
  final String hint;
  final bool opens;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return AppSection(
      label: title,
      footnote: AppHint(title: hint),
      child: AppCard(
        padding: EdgeInsets.zero,
        child: AppChoiceTiles<bool>(
          choices: [
            AppChoice(
              value: true,
              title: l10n.killSwitchOpenAnswer,
              icon: AppIcons.networkOpen,
            ),
            AppChoice(
              value: false,
              title: l10n.killSwitchClosedAnswer,
              icon: AppIcons.networkClosed,
            ),
          ],
          value: opens,
          onChanged: onChanged,
        ),
      ),
    );
  }
}

class _Invisibility extends ConsumerWidget {
  const _Invisibility({required this.enabled});

  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);

    return AppSection(
      label: l10n.killSwitchLocalNetworkGroup,
      footnote: AppHint(
        title: l10n.killSwitchInvisibleHintTitle,
        text: l10n.killSwitchInvisibleHintMessage,
        rememberAs: 'kill-switch-invisible',
      ),
      child: AppCard(
        padding: EdgeInsets.zero,
        child: AppSwitchTile(
          title: l10n.killSwitchInvisibleTitle,
          icon: AppIcons.invisible,
          subtitle: l10n.killSwitchInvisibleMessage,
          value: enabled,
          onChanged: (on) => _write(
            ref,
            l10n,
            (policies) => policies.setInvisibleOnLan(enabled: on),
          ),
        ),
      ),
    );
  }
}

class _SystemSetting extends ConsumerWidget {
  const _SystemSetting();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final system = ref.watch(systemAlwaysOnControllerProvider);
    final (status, tone) = switch (system) {
      (alwaysOn: true, lockdown: true) => (
        l10n.killSwitchAndroidOnTitle,
        AppStatusTone.good,
      ),
      (alwaysOn: true, lockdown: false) => (
        l10n.killSwitchAndroidNoLockdownTitle,
        AppStatusTone.warning,
      ),
      _ => (l10n.killSwitchAndroidTitle, AppStatusTone.neutral),
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The system exempts the VPN app itself, which carries name-rule bypass traffic.
        if (ref.watch(classifyingSessionProvider)) ...[
          AppBanner(
            kind: AppMessageKind.warning,
            title: l10n.killSwitchClassifierTitle,
            message: l10n.killSwitchClassifierMessage,
          ),
          SizedBox(height: spacing.lg),
        ],
        AppStage(
          title: l10n.killSwitchAndroidStageTitle,
          status: status,
          tone: tone,
          child: AppEvenRow(
            children: [
              AppStageWell(
                icon: AppIcons.security,
                title: l10n.killSwitchAndroidAlwaysOn,
                detail: _said(l10n, system.alwaysOn),
                tone: system.alwaysOn == true
                    ? AppStatusTone.good
                    : AppStatusTone.neutral,
                leads: false,
              ),
              AppStageWell(
                icon: AppIcons.protocol,
                title: l10n.killSwitchAndroidLockdown,
                detail: _said(l10n, system.lockdown),
                tone: switch (system) {
                  (alwaysOn: _, lockdown: true) => AppStatusTone.good,
                  (alwaysOn: true, lockdown: false) => AppStatusTone.warning,
                  _ => AppStatusTone.neutral,
                },
                leads: false,
              ),
            ],
          ),
        ),
        SizedBox(height: spacing.lg),
        AppButton(
          label: l10n.killSwitchAndroidOpen,
          icon: AppIcons.settings,
          expand: true,
          onPressed: () => _open(ref, l10n),
        ),
        SizedBox(height: spacing.sm),
        if (system.alwaysOn == null || system.lockdown == null)
          AppHint(title: l10n.killSwitchAndroidUnknownHint),
        AppHint(
          title: l10n.killSwitchAndroidHowTitle,
          text: l10n.killSwitchAndroidMessage,
          rememberAs: 'kill-switch-android-how',
        ),
      ],
    );
  }

  static String _said(AppLocalizations l10n, bool? on) => switch (on) {
    true => l10n.commonOn,
    false => l10n.commonOff,
    null => l10n.killSwitchAndroidUnknown,
  };

  Future<void> _open(WidgetRef ref, AppLocalizations l10n) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    final bool opened;
    try {
      opened = await ref.read(systemChannelProvider).openVpnSettings();
    } on PlatformFailure {
      toasts.warning(l10n.killSwitchAndroidNoScreen);
      return;
    }
    if (!opened) toasts.warning(l10n.killSwitchAndroidNoScreen);
  }
}

/// Removing one is undone from its toast, back into the place it held.
class _Resolvers extends ConsumerStatefulWidget {
  const _Resolvers({required this.servers});

  final List<String> servers;

  @override
  ConsumerState<_Resolvers> createState() => _ResolversState();
}

class _ResolversState extends ConsumerState<_Resolvers> {
  final TextEditingController _address = TextEditingController();

  String? _error;

  /// What is being stored, so a second press adds nothing.
  String? _storing;

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;

    return AppCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final server in widget.servers)
            AppListTile(
              title: server,
              monospace: true,
              trailing: AppGlyphButton(
                icon: AppIcons.delete,
                color: context.colors.danger,
                tooltip: l10n.commonDelete,
                onPressed: () => unawaited(_remove(server, l10n)),
              ),
            ),
          Padding(
            padding: EdgeInsets.all(spacing.md),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: AppTextField(
                    controller: _address,
                    hint: l10n.killSwitchDnsHint,
                    errorText: _error,
                    monospace: true,
                    inputFormatters: [
                      FilteringTextInputFormatter.deny(RegExp(r'\s')),
                    ],
                    onSubmitted: (_) => unawaited(_add(l10n)),
                  ),
                ),
                SizedBox(width: spacing.sm),
                AppButton(
                  label: l10n.commonAdd,
                  variant: AppButtonVariant.tonal,
                  onPressed: () => unawaited(_add(l10n)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// What is typed meanwhile stays.
  Future<void> _add(AppLocalizations l10n) async {
    final typed = _address.text;
    if (typed == _storing) return;
    final address = normalizeCidr(typed);
    if (address == null ||
        !address.endsWith('/32') && !address.endsWith('/128')) {
      setState(() => _error = l10n.killSwitchDnsInvalid);
      return;
    }
    final bare = address.split('/').first;
    if (widget.servers.contains(bare)) {
      setState(() => _error = l10n.killSwitchDnsDuplicate);
      return;
    }
    _storing = typed;
    final toasts = ref.read(toastQueueProvider.notifier);
    final stored = await ref
        .read(trafficPolicyControllerProvider.notifier)
        .editAllowedDnsServers(
          (servers) => servers.contains(bare) ? servers : [...servers, bare],
        );
    if (_storing == typed) _storing = null;
    if (stored case Failure(:final failure)) {
      toasts.failure(failure, l10n);
      return;
    }
    if (!mounted) return;
    if (_address.text == typed) _address.clear();
    setState(() => _error = null);
  }

  Future<void> _remove(String server, AppLocalizations l10n) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    final policies = ref.read(trafficPolicyControllerProvider.notifier);
    final place = widget.servers.indexOf(server);
    final removed = await policies.editAllowedDnsServers(
      (servers) => [
        for (final entry in servers)
          if (entry != server) entry,
      ],
    );
    if (removed case Failure(:final failure)) {
      toasts.failure(failure, l10n);
      return;
    }
    toasts.undoable(
      l10n.killSwitchDnsRemoved(server),
      undoLabel: l10n.commonUndo,
      onUndo: () async {
        final restored = await policies.editAllowedDnsServers(
          (servers) => servers.contains(server) ? servers : [...servers]
            ..insert(math.min(place, servers.length), server),
        );
        if (restored case Failure(:final failure)) {
          toasts.failure(failure, l10n);
        }
      },
    );
  }
}
