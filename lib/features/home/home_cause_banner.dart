import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../l10n/app_localizations.dart';
import '../../data/platform/link_opener.dart';
import '../../domain/connection/connection_state.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/message_kind.dart';
import 'connection_providers.dart';
import 'home_cause_providers.dart';
import 'service_banner.dart';
import 'start_guard_banner.dart';
import 'system_proxy_providers.dart';

class HomeCauseBanner extends ConsumerWidget {
  const HomeCauseBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cause = ref.watch(homeCauseControllerProvider);
    if (cause == null || cause.inRing) return const SizedBox.shrink();

    return Padding(
      padding: EdgeInsets.only(bottom: context.spacing.lg),
      child: switch (cause) {
        HomeWarning.service => const ServiceBanner(),
        HomeWarning.startGuard => const StartGuardBanner(),
        HomeWarning.killSwitchFailed => const _KillSwitchFailed(),
        HomeWarning.foreignTunnel => const _ForeignTunnel(),
        HomeWarning.deadProxy => const _SystemProxy(dead: true),
        HomeWarning.proxyInUse => const _SystemProxy(dead: false),
        HomeWarning.unsaved => AppBanner(
          kind: AppMessageKind.warning,
          message: AppLocalizations.of(context).homeSettingsUnsaved,
        ),
        HomeWarning.portal ||
        HomeWarning.offline ||
        HomeWarning.silence ||
        HomeWarning.unanswered ||
        HomeWarning.starved => const SizedBox.shrink(),
      },
    );
  }
}

class _KillSwitchFailed extends ConsumerWidget {
  const _KillSwitchFailed();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return AppBanner(
      kind: AppMessageKind.error,
      message:
          ref.watch(killSwitchStateControllerProvider) ==
              KillSwitchState.switchedOff
          ? l10n.sessionStateKillSwitchSwitchedOff
          : l10n.sessionStateKillSwitchFailed,
    );
  }
}

class _ForeignTunnel extends ConsumerWidget {
  const _ForeignTunnel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tunnels = ref.watch(foreignTunnelsControllerProvider);
    return AppBanner(
      kind: AppMessageKind.warning,
      message: AppLocalizations.of(
        context,
      ).homeTrafficCapturedBy(tunnels.map((tunnel) => tunnel.label).join(', ')),
    );
  }
}

class _SystemProxy extends ConsumerWidget {
  const _SystemProxy({required this.dead});

  final bool dead;

  static final Uri _settings = Uri.parse('ms-settings:network-proxy');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final address = switch (ref.watch(systemProxyProvider).value) {
      DeadSystemProxy(:final endpoint) => '${endpoint.host}:${endpoint.port}',
      _ => '',
    };
    return AppBanner(
      kind: dead ? AppMessageKind.warning : AppMessageKind.info,
      title: dead ? l10n.homeProxyDeadTitle : l10n.homeProxyInUseTitle,
      message: dead
          ? l10n.homeProxyDeadMessage(address)
          : l10n.homeProxyInUseMessage,
      action: AppButton(
        label: l10n.homeProxySettings,
        variant: AppButtonVariant.tonal,
        onPressed: () => unawaited(ref.read(linkOpenerProvider)(_settings)),
      ),
    );
  }
}
