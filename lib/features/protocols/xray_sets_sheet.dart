import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../data/config/saved_xray_sets.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_text_dialog.dart';
import 'xray_sets_providers.dart';

/// Null when closed without choosing. A chosen set has not touched the form
/// yet.
Future<SavedXraySet?> showXraySetsSheet(
  BuildContext context, {
  required Map<String, Object?> settings,
}) => showAppSheet<SavedXraySet>(
  context: context,
  title: AppLocalizations.of(context).xraySetsTitle,
  builder: (context) => _XraySets(settings: settings),
);

class _XraySets extends ConsumerWidget {
  const _XraySets({required this.settings});

  final Map<String, Object?> settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final saved =
        ref.watch(savedXraySetsControllerProvider).value ?? SavedXraySets.empty;
    final date = DateFormat.yMMMd(Localizations.localeOf(context).toString());

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!saved.isEmpty) ...[
          AppCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (index, set) in saved.sets.indexed)
                  AppListTile(
                    title: set.name,
                    subtitle:
                        '${xraySetDefaultName(set.settings)} · '
                        '${date.format(set.createdAt.toLocal())}',
                    onTap: () => Navigator.of(context).pop(set),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AppIconButton(
                          icon: AppIcons.exportConfig,
                          tooltip: l10n.xraySetExport,
                          onPressed: () => unawaited(_export(ref, l10n, set)),
                        ),
                        AppIconButton(
                          icon: AppIcons.delete,
                          tooltip: l10n.commonDelete,
                          danger: true,
                          onPressed: () =>
                              unawaited(_forget(ref, l10n, set, index)),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          SizedBox(height: spacing.md),
        ],
        AppCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppListTile(
                icon: AppIcons.create,
                title: l10n.xraySetSave,
                onTap: () => unawaited(_save(context, ref, l10n)),
              ),
              AppListTile(
                icon: AppIcons.file,
                title: l10n.xraySetImport,
                onTap: () => unawaited(_import(ref, l10n)),
              ),
            ],
          ),
        ),
        SizedBox(height: spacing.sm),
        AppHint(
          title: saved.isEmpty ? l10n.xraySetsEmpty : l10n.xraySetsHint,
          text: saved.isEmpty ? l10n.xraySetsHint : l10n.xraySetsHintDetails,
        ),
      ],
    );
  }

  Future<void> _save(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
  ) async {
    final sets = ref.read(savedXraySetsControllerProvider.notifier);
    final toasts = ref.read(toastQueueProvider.notifier);
    final name = await showTextDialog(
      context,
      title: l10n.xraySetSaveTitle,
      message: l10n.xraySetSaveMessage,
      current: xraySetDefaultName(settings),
    );
    if (name == null || name.isEmpty) return;
    final saved = await sets.save(
      SavedXraySet.of(
        name: name,
        settings: settings,
        createdAt: DateTime.now(),
      ),
    );
    switch (saved) {
      case Success():
        toasts.success(l10n.xraySetSaved);
      case Failure(:final failure):
        toasts.failure(failure, l10n);
    }
  }

  Future<void> _import(WidgetRef ref, AppLocalizations l10n) async {
    final sets = ref.read(savedXraySetsControllerProvider.notifier);
    final toasts = ref.read(toastQueueProvider.notifier);
    final text = await pickTextFile(ref, l10n, extensions: const ['json']);
    if (text == null) return;
    switch (decodeXraySetFile(text)) {
      case Failure(:final failure):
        toasts.failure(failure, l10n);
      case Success(value: (:final set, :final leftOut)):
        final saved = await sets.save(set);
        if (saved case Failure(:final failure)) {
          toasts.failure(failure, l10n);
        } else if (leftOut.isEmpty) {
          toasts.success(l10n.xraySetImported);
        } else {
          toasts.warning(
            l10n.xraySetImported,
            description: l10n.xraySetLeftOut(leftOut.join(', ')),
          );
        }
    }
  }

  Future<void> _export(
    WidgetRef ref,
    AppLocalizations l10n,
    SavedXraySet set,
  ) => saveTextAsFile(
    ref,
    l10n,
    fileName: '${_fileStem(set.name)}.json',
    text: encodeXraySetFile(set),
  );

  /// Gone at once, the undo puts it back where it stood.
  Future<void> _forget(
    WidgetRef ref,
    AppLocalizations l10n,
    SavedXraySet set,
    int index,
  ) async {
    final sets = ref.read(savedXraySetsControllerProvider.notifier);
    final toasts = ref.read(toastQueueProvider.notifier);
    if (await sets.forget(set.id) case Failure(:final failure)) {
      toasts.failure(failure, l10n);
      return;
    }
    toasts.undoable(
      l10n.protocolSetDeleted,
      description: set.name,
      undoLabel: l10n.commonUndo,
      onUndo: () => unawaited(sets.putBack(set, index)),
    );
  }

  /// A name may carry a slash or a colon, which no file system takes.
  static String _fileStem(String name) {
    final stem = name.replaceAll(RegExp(r'[\\/:*?"<>|]+'), '_').trim();
    return stem.isEmpty ? 'xray' : stem;
  }
}
