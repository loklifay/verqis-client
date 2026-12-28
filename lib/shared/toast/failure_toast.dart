import '../../core/errors.dart';
import '../../l10n/app_localizations.dart';
import '../l10n/failure_message.dart';
import '../widgets/message_kind.dart';
import 'toast_queue.dart';

/// An outside refusal is a warning. Only a broken assumption of this build is
/// an error, so the red card keeps its meaning.
extension FailureToast on ToastQueue {
  void failure(AppFailure failure, AppLocalizations l10n) => show(
    failure.expected ? AppMessageKind.warning : AppMessageKind.error,
    failure.localized(l10n),
  );
}
