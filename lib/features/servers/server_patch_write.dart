import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/result.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import 'server_patches_providers.dart';

/// [withServerPatches] for a widget: through the container, so the action goes
/// on once its screen is gone.
Future<T> withScopedServerPatches<T>(
  ProviderContainer scope,
  String serverId,
  Future<T> Function(ServerPatchesController patches) action,
) async {
  final provider = serverPatchesControllerProvider(serverId);
  final held = scope.listen(provider, (_, _) {});
  try {
    return await action(scope.read(provider.notifier));
  } finally {
    held.close();
  }
}

/// False once a toast has said why the server did not take it. [working] is
/// said meanwhile.
Future<bool> writeServerPatches(
  ProviderContainer scope,
  AppLocalizations l10n,
  String serverId, {
  required Future<Result<void>> Function(ServerPatchesController patches) write,
  String? working,
}) async {
  final toasts = scope.read(toastQueueProvider.notifier);
  final shown = working == null ? null : toasts.working(working);
  try {
    switch (await withScopedServerPatches(scope, serverId, write)) {
      case Success():
        return true;
      case Failure(:final failure):
        toasts.failure(failure, l10n);
        return false;
    }
  } finally {
    if (shown != null) toasts.dismiss(shown);
  }
}
