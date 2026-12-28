import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/result.dart';
import '../../data/share/file_exchange.dart';
import '../../data/share/share_providers.dart';
import '../../l10n/app_localizations.dart';
import '../toast/failure_toast.dart';
import '../toast/toast_queue.dart';

/// The toast queue is read before the await: the screen may be gone by then.
Future<void> copyText(WidgetRef ref, AppLocalizations l10n, String text) async {
  final toasts = ref.read(toastQueueProvider.notifier);
  await Clipboard.setData(ClipboardData(text: text));
  toasts.success(l10n.commonCopied);
}

/// The clipboard's text without the spaces around it, or null once a warning
/// said there is none. The screen may be gone when this answers.
Future<String?> pasteText(WidgetRef ref, AppLocalizations l10n) async {
  final toasts = ref.read(toastQueueProvider.notifier);
  final data = await Clipboard.getData(Clipboard.kTextPlain);
  final text = data?.text?.trim() ?? '';
  if (text.isNotEmpty) return text;
  toasts.warning(l10n.commonClipboardEmpty);
  return null;
}

/// [pasteText] into [field] of the screen of [context]. [changed] hears it as
/// typing, which text set from code does not.
Future<void> pasteInto(
  BuildContext context,
  WidgetRef ref,
  TextEditingController field,
  ValueChanged<String> changed,
) async {
  final text = await pasteText(ref, AppLocalizations.of(context));
  if (text == null || !context.mounted) return;
  field.text = text;
  changed(text);
}

/// Null when nothing was picked or the file could not be read. The reason is
/// already on screen.
Future<String?> pickTextFile(
  WidgetRef ref,
  AppLocalizations l10n, {
  List<String> extensions = const [],
}) async {
  final toasts = ref.read(toastQueueProvider.notifier);
  final picked = await ref
      .read(fileExchangeProvider)
      .readTextFile(extensions: extensions);
  switch (picked) {
    case Success(:final value):
      return value;
    case Failure(:final failure):
      toasts.failure(failure, l10n);
      return null;
  }
}

/// [pickTextFile] for a file that is not text.
Future<Uint8List?> pickFile(
  WidgetRef ref,
  AppLocalizations l10n, {
  List<String> extensions = const [],
}) async {
  final toasts = ref.read(toastQueueProvider.notifier);
  final picked = await ref
      .read(fileExchangeProvider)
      .readFile(extensions: extensions);
  switch (picked) {
    case Success(:final value):
      return value;
    case Failure(:final failure):
      toasts.failure(failure, l10n);
      return null;
  }
}

/// Silent when the dialog was dismissed.
Future<void> saveTextAsFile(
  WidgetRef ref,
  AppLocalizations l10n, {
  required String fileName,
  required String text,
}) async {
  final toasts = ref.read(toastQueueProvider.notifier);
  final saved = await ref
      .read(fileExchangeProvider)
      .saveTextFile(fileName: fileName, text: text);
  if (savedMessage(toasts, l10n, saved, l10n.shareSaved) case final message?) {
    toasts.success(message);
  }
}

/// What a finished save says: [done] where a person picked the place, the
/// name it got where it went straight to Downloads. Null when nothing was
/// saved, and a failure is shown here.
String? savedMessage(
  ToastQueue toasts,
  AppLocalizations l10n,
  Result<SavedFile?> saved,
  String done,
) {
  switch (saved) {
    case Failure(:final failure):
      toasts.failure(failure, l10n);
      return null;
    case Success(value: null):
      return null;
    case Success(value: (downloadsName: final String name)):
      return l10n.fileSavedToDownloads(name);
    case Success():
      return done;
  }
}
