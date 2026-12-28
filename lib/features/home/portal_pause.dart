import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../data/platform/haptics.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_button.dart';
import '../settings/settings_providers.dart';
import '../traffic/traffic_providers.dart';
import 'connection_fallback_providers.dart';
import 'connection_providers.dart';
import 'home_cause_providers.dart';

const Duration _portalPause = Duration(minutes: 5);

/// A pause with the network open for a captive portal's sign-in page. Desktop
/// only: Android's sign-in activity binds to the network itself. After a
/// failure only under strict mode, since otherwise nothing blocks the page.
class PortalPause extends ConsumerWidget {
  const PortalPause({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(onDesktopHostProvider) ||
        ref.watch(homeCauseControllerProvider) != HomeWarning.portal ||
        (ref.watch(displayedConnectionStatusProvider) ==
                ConnectionStatus.failed &&
            ref.watch(activeTrafficPolicyProvider).killSwitch !=
                KillSwitchMode.strict)) {
      return const SizedBox.shrink();
    }

    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: EdgeInsets.only(top: context.spacing.xs),
      child: AppButton(
        label: l10n.homePortalOpenNetwork,
        icon: AppIcons.pause,
        variant: AppButtonVariant.text,
        onPressed: () => _open(ref, l10n),
      ),
    );
  }

  Future<void> _open(WidgetRef ref, AppLocalizations l10n) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    ref.read(hapticsControllerProvider.notifier).play(AppHaptic.press);
    switch (await ref
        .read(connectionStateControllerProvider.notifier)
        .pause(_portalPause, openNetwork: true)) {
      case Failure(:final failure):
        toasts.failure(failure, l10n);
      case Success():
        break;
    }
  }
}
