import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../data/platform/haptics.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_reveal.dart';
import '../settings/settings_providers.dart';
import 'connection_fallback_providers.dart';
import 'next_attempt_providers.dart';

/// Gives up on a session that broke: calls the next try off and opens the
/// network the soft kill switch closed.
class GiveUpControl extends ConsumerStatefulWidget {
  const GiveUpControl({super.key});

  @override
  ConsumerState<GiveUpControl> createState() => _GiveUpControlState();
}

class _GiveUpControlState extends ConsumerState<GiveUpControl> {
  bool _asked = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final opens = ref.watch(networkOpensByStopProvider);
    final retrying = ref.watch(
      nextAttemptProvider.select((next) => next != null),
    );
    return AppReveal(
      child: !opens && !retrying
          ? null
          : Padding(
              padding: EdgeInsets.only(top: context.spacing.sm),
              child: AppButton(
                label: opens ? l10n.homeOpenNetwork : l10n.homeCancelConnecting,
                icon: opens ? AppIcons.networkOpen : AppIcons.close,
                variant: AppButtonVariant.text,
                onPressed: _asked ? null : () => unawaited(_giveUp(l10n)),
              ),
            ),
    );
  }

  Future<void> _giveUp(AppLocalizations l10n) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    ref.read(hapticsControllerProvider.notifier).play(AppHaptic.press);
    setState(() => _asked = true);
    final result = await ref
        .read(connectionFallbackControllerProvider.notifier)
        .giveUp();
    if (result case Failure(:final failure)) toasts.failure(failure, l10n);
    if (mounted) setState(() => _asked = false);
  }
}
