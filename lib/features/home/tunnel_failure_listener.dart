import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/router.dart';
import '../../app/setting_links.dart';
import '../../app/setting_navigation.dart';
import '../../core/errors.dart';
import '../../core/result.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/message_kind.dart';
import '../servers/provider_rules_providers.dart';
import 'connection_providers.dart';

class TunnelFailureListener extends ConsumerWidget {
  const TunnelFailureListener({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen<AppFailure?>(tunnelFailureControllerProvider, (previous, next) {
      if (next == null) return;
      final l10n = AppLocalizations.of(context);
      final toasts = ref.read(toastQueueProvider.notifier);
      if (next case ConfigFailure(
        reason: ConfigFailureReason.providerRulesUnreadable,
        detail: final serverId,
      )) {
        final rules = ref.read(providerRulesControllerProvider.notifier);
        toasts.show(
          AppMessageKind.warning,
          next.localized(l10n),
          actionLabel: l10n.providerRulesGoWithout,
          onAction: () async {
            if (await rules.goWithout(serverId) case Failure(:final failure)) {
              toasts.failure(failure, l10n);
            }
          },
        );
        return;
      }
      if (!refusesProxySettings(next)) {
        toasts.failure(next, l10n);
        return;
      }
      // Stands above the router, where a context finds no navigator.
      final router = ref.read(routerProvider);
      toasts.show(
        AppMessageKind.warning,
        next.localized(l10n),
        actionLabel: l10n.screenProxy,
        onAction: () => router.openSetting(SettingLink.proxy),
      );
    });
    return child;
  }
}
