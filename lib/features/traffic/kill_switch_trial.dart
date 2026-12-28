import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/format/session_duration.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_even_row.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/message_kind.dart';
import '../home/connection_providers.dart';
import 'kill_switch_actions.dart';
import 'kill_switch_trial_providers.dart';

/// Offers the strict mode for a while, and while it is tried, the choice
/// between keeping it and taking it back.
class KillSwitchTrial extends ConsumerWidget {
  const KillSwitchTrial({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final running = ref.watch(killSwitchTrialEndControllerProvider) != null;
    final offer = ref.watch(killSwitchTrialOfferProvider);
    return AppReveal(
      child: !running && offer == KillSwitchTrialOffer.none
          ? null
          : Padding(
              padding: EdgeInsets.only(top: context.spacing.md),
              child: running ? const _Running() : _Offer(offer: offer),
            ),
    );
  }
}

class _Offer extends ConsumerWidget {
  const _Offer({required this.offer});

  final KillSwitchTrialOffer offer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final asking = ref.watch(killSwitchTrialControllerProvider);
    final blocked = offer == KillSwitchTrialOffer.localNetworkInTheWay;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppButton(
          label: l10n.killSwitchTrial,
          icon: AppIcons.killSwitch,
          variant: AppButtonVariant.tonal,
          onPressed: blocked || asking
              ? null
              : () => unawaited(_begin(context, ref, l10n)),
        ),
        if (blocked) AppHint(title: l10n.killSwitchLocalNetworkConflict),
      ],
    );
  }

  Future<void> _begin(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
  ) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    final trial = ref.read(killSwitchTrialControllerProvider.notifier);
    final confirmed = await showAppConfirm(
      context: context,
      title: l10n.killSwitchTrialTitle,
      message: l10n.killSwitchTrialMessage,
      icon: AppIcons.killSwitch,
      confirmLabel: l10n.killSwitchTrial,
    );
    if (!confirmed) return;
    if (!await trial.begin()) toasts.error(l10n.killSwitchTrialNotStarted);
  }
}

class _Running extends ConsumerWidget {
  const _Running();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final asking = ref.watch(killSwitchTrialControllerProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _Countdown(),
        SizedBox(height: context.spacing.sm),
        AppEvenRow(
          children: [
            AppButton(
              label: l10n.killSwitchTrialKeep,
              icon: AppIcons.killSwitch,
              onPressed: asking
                  ? null
                  : () => unawaited(
                      chooseKillSwitchMode(context, ref, KillSwitchMode.strict),
                    ),
            ),
            AppButton(
              label: l10n.commonUndo,
              icon: AppIcons.undo,
              variant: AppButtonVariant.tonal,
              onPressed: asking
                  ? null
                  : () => unawaited(endKillSwitchTrial(ref, l10n)),
            ),
          ],
        ),
      ],
    );
  }
}

Future<void> endKillSwitchTrial(WidgetRef ref, AppLocalizations l10n) async {
  final toasts = ref.read(toastQueueProvider.notifier);
  final trial = ref.read(killSwitchTrialControllerProvider.notifier);
  if (!await trial.end()) toasts.error(l10n.killSwitchTrialNotEnded);
}

class _Countdown extends ConsumerStatefulWidget {
  const _Countdown();

  @override
  ConsumerState<_Countdown> createState() => _CountdownState();
}

class _CountdownState extends ConsumerState<_Countdown> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final left = ref.watch(killSwitchTrialEndControllerProvider)?.left;
    return AppBanner(
      kind: AppMessageKind.warning,
      title: l10n.killSwitchTrialRunning,
      message: l10n.killSwitchTrialLeft(formatCountdown(left ?? Duration.zero)),
    );
  }
}
