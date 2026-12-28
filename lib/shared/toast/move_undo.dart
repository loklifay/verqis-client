import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/result.dart';
import '../../l10n/app_localizations.dart';
import 'failure_toast.dart';
import 'toast_queue.dart';

/// Waits for a move a drop made and offers it back, in a toast that counts
/// what it moved. [move] yields where things stood, which [back] restores.
Future<void> offerMoveBack<T>(
  WidgetRef ref,
  AppLocalizations l10n, {
  required int count,
  required Future<Result<T>> move,
  required Future<Result<void>> Function(T places) back,
}) async {
  final toasts = ref.read(toastQueueProvider.notifier);
  switch (await move) {
    case Failure(:final failure):
      toasts.failure(failure, l10n);
    case Success(value: final places):
      toasts.undoable(
        l10n.commonMoved(count),
        undoLabel: l10n.commonUndo,
        onUndo: () async {
          if (await back(places) case Failure(:final failure)) {
            toasts.failure(failure, l10n);
          }
        },
      );
  }
}
