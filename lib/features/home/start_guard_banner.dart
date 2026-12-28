import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../domain/connection/connection_state.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/message_kind.dart';
import '../servers/servers_providers.dart';
import 'connect_readiness.dart';
import 'connection_fallback_providers.dart';

class StartGuardBanner extends ConsumerWidget {
  const StartGuardBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final servers =
        ref.watch(serversControllerProvider).value?.servers.length ?? 0;
    final idle = switch (ref.watch(displayedConnectionStatusProvider)) {
      ConnectionStatus.disconnected || ConnectionStatus.failed => true,
      _ => false,
    };
    final actions = <Widget>[
      if (servers > 1)
        AppButton(
          label: l10n.homeStartGuardChangeServer,
          variant: AppButtonVariant.tonal,
          onPressed: () => unawaited(context.push(AppRoutes.servers)),
        ),
      if (idle && ref.watch(connectBlockProvider) == null)
        AppButton(
          label: l10n.homeConnect,
          variant: AppButtonVariant.tonal,
          onPressed: () => unawaited(
            ref.read(connectionFallbackControllerProvider.notifier).connect(),
          ),
        ),
    ];

    return AppBanner(
      kind: AppMessageKind.warning,
      title: l10n.homeStartGuardTitle,
      message: l10n.homeStartGuardMessage,
      action: actions.isEmpty
          ? null
          : Wrap(
              spacing: spacing.sm,
              runSpacing: spacing.sm,
              children: actions,
            ),
    );
  }
}
