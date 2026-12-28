import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';

import '../../core/errors.dart';
import '../../data/platform/platform_providers.dart';
import '../../data/platform/system_channel.dart';
import '../../l10n/app_localizations.dart';
import 'failure_toast.dart';
import 'toast_queue.dart';

/// Opens a page of the system's own settings through [open], saying so when
/// the system has none to show. The toast queue is read before the await.
Future<void> openSystemPage(
  WidgetRef ref,
  AppLocalizations l10n,
  Future<bool> Function(SystemChannel channel) open,
) async {
  final toasts = ref.read(toastQueueProvider.notifier);
  try {
    if (!await open(ref.read(systemChannelProvider))) {
      toasts.warning(l10n.systemSettingsUnavailable);
    }
  } on PlatformFailure catch (failure) {
    toasts.failure(failure, l10n);
  }
}

/// A widget that asks the system a question of its own, such as a permission.
mixin SystemQuestion<W extends ConsumerStatefulWidget> on ConsumerState<W> {
  bool asking = false;

  /// What the system answered, with [granted] read again. Null once a failure
  /// has been shown or the widget is gone.
  Future<T?> askSystem<T>(
    AppLocalizations l10n,
    Future<T> Function(SystemChannel channel) ask, {
    required ProviderOrFamily granted,
  }) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    setState(() => asking = true);
    try {
      final answer = await ask(ref.read(systemChannelProvider));
      if (!mounted) return null;
      ref.invalidate(granted);
      return answer;
    } on PlatformFailure catch (failure) {
      toasts.failure(failure, l10n);
      return null;
    } finally {
      if (mounted) setState(() => asking = false);
    }
  }
}
