import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/result.dart';
import '../../domain/server/fallback_scope.dart';
import '../../domain/server/server.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_choice.dart';
import '../home/connection_fallback_providers.dart';
import '../settings/settings_providers.dart';
import 'servers_providers.dart';

/// How far the fallback chain goes from [server], each choice saying what it
/// would try. Nothing while the chain is off.
class FallbackScopeSection extends ConsumerWidget {
  const FallbackScopeSection({required this.server, super.key});

  final Server server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final servers = ref.watch(serversControllerProvider).value;
    if (servers == null ||
        !ref.watch(connectionFallbackEnabledControllerProvider)) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context);
    String reach(FallbackScope scope) {
      final (:ways, servers: count) = fallbackReach(servers, server, scope);
      return l10n.fallbackScopeReach(ways, count);
    }

    final grouped = servers.catalog.groupOf(server.id) != null;
    return AppSection(
      label: l10n.fallbackScopeTitle,
      child: AppCard(
        padding: EdgeInsets.zero,
        child: AppChoiceList<FallbackScope>(
          value: server.fallbackScope,
          choices: [
            AppChoice(
              value: FallbackScope.server,
              title: l10n.fallbackScopeServer,
              caption: reach(FallbackScope.server),
            ),
            AppChoice(
              value: FallbackScope.group,
              title: l10n.fallbackScopeGroup,
              caption: grouped
                  ? reach(FallbackScope.group)
                  : l10n.fallbackScopeNoGroup,
            ),
            AppChoice(
              value: FallbackScope.list,
              title: l10n.fallbackScopeList,
              caption: reach(FallbackScope.list),
            ),
          ],
          onChanged: (scope) => unawaited(_choose(ref, l10n, scope)),
        ),
      ),
    );
  }

  Future<void> _choose(
    WidgetRef ref,
    AppLocalizations l10n,
    FallbackScope scope,
  ) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    final saved = await ref
        .read(serversControllerProvider.notifier)
        .setFallbackScope(server.id, scope);
    if (saved case Failure(:final failure)) toasts.failure(failure, l10n);
  }
}
