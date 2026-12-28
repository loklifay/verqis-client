import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/setting_links.dart';
import '../../app/setting_navigation.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../data/desktop/service_client.dart';
import '../../data/desktop/service_providers.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/message_kind.dart';
import '../home/connection_providers.dart';
import 'kill_switch_in_force.dart';
import 'kill_switch_trial.dart';
import 'traffic_providers.dart';

/// The block's permit names the service, not this application, so SSH work
/// times out like a broken host. Read off what the service reports, not the mode.
class StrictKillSwitchBanner extends ConsumerWidget {
  const StrictKillSwitchBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hold = _holdOf(ref);
    if (hold == null) return const SizedBox.shrink();

    final l10n = AppLocalizations.of(context);
    final mode = ref.watch(
      activeTrafficPolicyProvider.select((policy) => policy.killSwitch),
    );
    final tried = ref.watch(killSwitchTrialEndControllerProvider) != null;
    final turnsOff =
        hold == _Hold.blocks && (tried || mode != KillSwitchMode.off);

    final (title, message) = switch (hold) {
      _Hold.blocks => (
        l10n.killSwitchBlocksNetworkTitle,
        mode == KillSwitchMode.strict
            ? l10n.killSwitchBlocksNetworkMessage
            : l10n.killSwitchBlocksNetworkHeldMessage,
      ),
      _Hold.orphaned => (
        l10n.sessionStateKillSwitchOrphaned,
        l10n.sessionStateKillSwitchOrphanedMessage,
      ),
      _Hold.unknown => (
        l10n.killSwitchUnknownTitle,
        l10n.killSwitchUnknownMessage,
      ),
    };

    return Padding(
      padding: EdgeInsets.only(bottom: context.spacing.md),
      child: AppBanner(
        kind: hold == _Hold.unknown
            ? AppMessageKind.warning
            : AppMessageKind.important,
        title: title,
        message: message,
        action: turnsOff
            ? AppButton(
                label: l10n.killSwitchTurnOff,
                icon: AppIcons.killSwitch,
                variant: AppButtonVariant.tonal,
                onPressed: () => unawaited(
                  tried
                      ? endKillSwitchTrial(ref, l10n)
                      : ref
                            .read(trafficPolicyControllerProvider.notifier)
                            .setKillSwitch(KillSwitchMode.off),
                ),
              )
            : AppButton(
                label: l10n.killSwitchOpenSettings,
                icon: AppIcons.killSwitch,
                variant: AppButtonVariant.tonal,
                onPressed: () =>
                    GoRouter.of(context).openSetting(SettingLink.killSwitch),
              ),
      ),
    );
  }
}

enum _Hold {
  /// The service blocks everything outside a tunnel, and none is up.
  blocks,

  /// Filters stand that no mode asks for.
  orphaned,

  /// The service does not answer, and the strict mode's filters outlive it.
  unknown,
}

/// Null where nothing blocks this application.
_Hold? _holdOf(WidgetRef ref) {
  final service = ref.watch(desktopServiceStatusProvider);
  if (service is! AsyncData<ServiceStatus>) return null;
  final state = ref.watch(killSwitchStateControllerProvider);
  if (service.value != ServiceStatus.ready) {
    if (killSwitchServiceMissing(ref)) return null;
    final strict =
        ref.watch(
          activeTrafficPolicyProvider.select((policy) => policy.killSwitch),
        ) ==
        KillSwitchMode.strict;
    return strict || state.closesNetwork ? _Hold.unknown : null;
  }
  return switch (state) {
    KillSwitchState.orphaned => _Hold.orphaned,
    KillSwitchState.blocking || KillSwitchState.kept
        when ref.watch(connectionStateControllerProvider) !=
                ConnectionStatus.connected &&
            ref.watch(killSwitchProgramsControllerProvider) == 0 =>
      _Hold.blocks,
    _ => null,
  };
}
