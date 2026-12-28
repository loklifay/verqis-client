import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/platform/platform_providers.dart';
import '../../data/platform/system_channel.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/private_text.dart';
import 'privacy_providers.dart';
import '../../shared/widgets/app_modal.dart';
import '../../shared/icons/app_icons.dart';
import '../servers/servers_providers.dart';
import '../traffic/traffic_providers.dart';

/// The strict split tunnelling self-check (issue amnezia-client#2457). Shows
/// the server's own address, which an excluded app would learn where the
/// strict guard is off.
Future<void> showLeakProbe(
  BuildContext context,
  WidgetRef ref,
  AppLocalizations l10n,
) {
  final probe = ref.read(systemChannelProvider).probeTunnelLeak();
  final policy = ref.read(activeTrafficPolicyProvider);
  final onDesktop = ref.read(onDesktopHostProvider);
  final exposure = !policy.leavesAppsOut(onDesktop: onDesktop)
      ? _Exposure.noneExcluded
      : policy.strictSplitTunnel &&
            (ref.read(activeProtocolProvider)?.gatesStrictSplit ?? false)
      ? _Exposure.guarded
      : _Exposure.open;
  return showAppDialog<void>(
    context: context,
    builder: (context) => AppDialog(
      icon: AppIcons.killSwitch,
      title: l10n.leakCheckTitle,
      content: _LeakProbeBody(probe: probe, exposure: exposure, l10n: l10n),
      answers: [
        AppAnswer.dismiss(
          label: l10n.commonClose,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    ),
  );
}

/// The probe runs as this app, which the strict guard always admits, so what an
/// excluded one would read follows from the session's settings.
enum _Exposure { noneExcluded, guarded, open }

class _LeakProbeBody extends StatelessWidget {
  const _LeakProbeBody({
    required this.probe,
    required this.exposure,
    required this.l10n,
  });

  final Future<TunnelLeakProbe> probe;
  final _Exposure exposure;
  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) {
    final spacing = context.spacing;
    return FutureBuilder<TunnelLeakProbe>(
      future: probe,
      builder: (context, snapshot) {
        final TunnelLeakProbe? result = snapshot.data;
        final running = snapshot.connectionState == ConnectionState.waiting;
        final address = running ? null : result?.exitAddress;

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            switch ((running, result)) {
              (true, _) => AppStatusLine(text: l10n.leakCheckRunning),
              (_, TunnelLeakProbe(tunnelUp: true, exitAddress: null)) =>
                AppStatusLine(text: l10n.leakCheckUnanswered),
              (_, TunnelLeakProbe(tunnelUp: true)) => AppStatusLine(
                text: l10n.leakCheckReached,
                tone: exposure == _Exposure.open
                    ? AppStatusTone.warning
                    : AppStatusTone.good,
                details: switch (exposure) {
                  _Exposure.noneExcluded => l10n.leakCheckNoneExcluded,
                  _Exposure.guarded => l10n.leakCheckGuarded,
                  _Exposure.open => l10n.leakCheckReachedDetail,
                },
              ),
              _ => AppStatusLine(text: l10n.leakCheckNoTunnel),
            },
            if (address != null) ...[
              SizedBox(height: spacing.sm),
              PrivateText(
                address,
                category: PrivacyCategory.addresses,
                style: context.typography.mono.copyWith(
                  color: context.colors.textPrimary,
                ),
              ),
            ],
            SizedBox(height: spacing.md),
            AppHint(title: l10n.leakCheckHint),
          ],
        );
      },
    );
  }
}
