import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../app/setting_links.dart';
import '../../app/setting_navigation.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../data/backup/backup_codec.dart';
import '../../data/backup/backup_repository.dart';
import '../../data/backup/compatible_backup.dart';
import '../../data/backup/local_copies.dart';
import '../../data/backup/webdav_account.dart';
import '../../data/platform/platform_providers.dart';
import '../../data/share/file_exchange.dart';
import '../../data/share/share_providers.dart';
import '../../data/storage/storage_providers.dart';
import '../../data/traffic/rule_list_index.dart';
import '../../data/traffic/site_list_codec.dart';
import '../../data/traffic/traffic_policy_codec.dart';
import '../../domain/settings/privacy.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_even_row.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_selection_bar.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/setting_anchor.dart';
import '../traffic/rule_list_providers.dart';
import '../traffic/site_list_actions.dart';
import '../traffic/traffic_providers.dart';
import 'backup_parts.dart';
import 'backup_restore_providers.dart';
import 'webdav_providers.dart';

/// The file carries SSH passwords and keys, compressed but readable unless the
/// optional passphrase seals it. A copy for the original client is never sealed.
class BackupScreen extends ConsumerStatefulWidget {
  const BackupScreen({this.incoming, super.key});

  /// A backup file opened from outside the app, restored as soon as the screen
  /// is up. Null when the person navigated here themselves.
  final BackupFile? incoming;

  @override
  ConsumerState<BackupScreen> createState() => _BackupScreenState();
}

/// Where a backup being restored came from: its panel unfolds there.
enum _Source { file, storage, copy }

typedef _Origin = ({_Source source, DateTime? copy});

/// A backup opened for a restore: sealed until its passphrase is given.
@immutable
final class _Reading {
  const _Reading.sealed(this.origin, BackupFile this.file, {this.stored})
    : entries = null,
      contents = null;

  const _Reading.opened(
    this.origin,
    Map<String, Object?> this.entries,
    BackupContents this.contents, {
    this.stored,
  }) : file = null;

  final _Origin origin;

  final StoredCopy? stored;
  final BackupFile? file;
  final Map<String, Object?>? entries;
  final BackupContents? contents;
}

/// What runs, so its own button spins while every other waits.
enum _Task { save, upload, download, open, restore, delete }

class _BackupScreenState extends ConsumerState<BackupScreen> {
  final TextEditingController _passphrase = TextEditingController();

  _Task? _task;

  /// What there is to save, null while it is read.
  Result<BackupContents>? _contents;

  /// The parts unticked for the next save. A part that appears later is in.
  final Set<BackupSection> _leftOut = {};
  bool _compatible = false;

  _Reading? _reading;

  /// The copies picked while the list is in selection mode, by when each was
  /// taken.
  Set<DateTime>? _selected;

  /// Deleted copies still listed until the list is read again.
  Set<DateTime> _hidden = const {};

  bool get _busy => _task != null;

  @override
  void initState() {
    super.initState();
    unawaited(_readContents());
    final incoming = widget.incoming;
    if (incoming != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_show(incoming, (source: _Source.file, copy: null)));
      });
    }
  }

  @override
  void dispose() {
    _passphrase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final opens = ref.watch(deviceTraitsControllerProvider).opensDocuments;
    final copies = switch (ref.watch(localCopiesProvider).value) {
      Success(:final value) => [
        for (final copy in value)
          if (!_hidden.contains(copy.takenAt)) copy,
      ],
      _ => null,
    };
    final selected = _selected;

    return AppScreen(
      title: l10n.screenBackup,
      wide: true,
      bottom: selected == null
          ? null
          : AppSelectionBar(
              count: selected.length,
              onSelectAll: () => setState(
                () => _selected = {
                  for (final copy in copies ?? const <LocalCopy>[])
                    copy.takenAt,
                },
              ),
              actions: [
                AppSelectionAction(
                  icon: AppIcons.delete,
                  label: l10n.commonDelete,
                  danger: true,
                  onPressed: selected.isEmpty || _busy
                      ? null
                      : () => unawaited(
                          _deleteCopies([
                            for (final copy in copies ?? const <LocalCopy>[])
                              if (selected.contains(copy.takenAt)) copy,
                          ]),
                        ),
                ),
              ],
              onClose: () => setState(() => _selected = null),
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppSectionColumns.single(
            blocks: [
              _BackupStage(copies: copies),
              SettingAnchor(
                link: SettingLink.backupExport,
                child: _SaveGroup(
                  contents: _contents,
                  leftOut: _leftOut,
                  compatible: _compatible,
                  passphrase: _passphrase,
                  busy: _busy,
                  saving: _task == _Task.save,
                  onPart: (section, {required bool on}) => setState(
                    () => on ? _leftOut.remove(section) : _leftOut.add(section),
                  ),
                  onCompatible: (compatible) =>
                      setState(() => _compatible = compatible),
                  onSave: () => unawaited(_export()),
                ),
              ),
              if (opens || _reading?.origin.source == _Source.file)
                SettingAnchor(
                  link: SettingLink.backupRestore,
                  child: _RestoreGroup(
                    opens: opens,
                    busy: _busy,
                    opening: _task == _Task.open,
                    onPick: () => unawaited(_importFile()),
                    panel: _panel((source: _Source.file, copy: null)),
                  ),
                ),
              if (copies == null || copies.isNotEmpty)
                SettingAnchor(
                  link: SettingLink.backupLocalCopies,
                  child: _CopiesGroup(
                    copies: copies,
                    selected: selected,
                    busy: _busy,
                    open: _reading?.origin.copy,
                    panel: (copy) =>
                        _panel((source: _Source.copy, copy: copy.takenAt)),
                    onTap: _onCopyTap,
                    onSelect: (copy) => setState(() {
                      _selected = {if (copy != null) copy.takenAt};
                      if (_reading?.origin.source == _Source.copy) {
                        _reading = null;
                      }
                    }),
                  ),
                ),
              SettingAnchor(
                link: SettingLink.backupWebDav,
                child: _WebDavGroup(
                  passphrase: _passphrase,
                  asksPassphrase: _compatible,
                  busy: _busy,
                  task: _task,
                  onUpload: () => unawaited(_upload()),
                  onRestore: () => unawaited(_restoreFromStorage()),
                  panel: _panel((source: _Source.storage, copy: null)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// The restore unfolded under [origin], or null while none is open there.
  Widget? _panel(_Origin origin) {
    final reading = _reading;
    if (reading == null || reading.origin != origin) return null;
    return BackupRestorePanel(
      key: ObjectKey(reading),
      contents: reading.contents,
      busy: _busy,
      onCancel: () => setState(() => _reading = null),
      onOpen: (passphrase) => unawaited(_openSealed(reading, passphrase)),
      onRestore: (choice) => unawaited(_restore(reading, choice)),
    );
  }

  void _onCopyTap(LocalCopy copy) {
    final selected = _selected;
    if (selected != null) {
      setState(
        () => _selected = selected.contains(copy.takenAt)
            ? ({...selected}..remove(copy.takenAt))
            : {...selected, copy.takenAt},
      );
      return;
    }
    final origin = (source: _Source.copy, copy: copy.takenAt);
    setState(
      () => _reading = _reading?.origin == origin
          ? null
          : _Reading.opened(origin, copy.entries, describeBackup(copy.entries)),
    );
  }

  Future<T> _running<T>(_Task task, Future<T> Function() work) async {
    setState(() => _task = task);
    try {
      return await work();
    } finally {
      if (mounted) setState(() => _task = null);
    }
  }

  Future<void> _readContents() async {
    final repository = await ref.read(backupRepositoryProvider.future);
    final everything = await repository.collect();
    if (!mounted) return;
    setState(
      () => _contents = switch (everything) {
        Success(:final value) => Result.success(describeBackup(value)),
        Failure(:final failure) => Result.failure(failure),
      },
    );
  }

  Set<BackupSection> _chosenToSave(BackupContents contents) => {
    for (final section in sectionsIn(contents))
      if (!_leftOut.contains(section) &&
          (!_compatible || compatibleSections.contains(section)))
        section,
  };

  Future<void> _export() async {
    if (_busy) return;
    final contents = switch (_contents) {
      Success(:final value) => value,
      _ => null,
    };
    if (contents == null) return;
    final sections = _chosenToSave(contents);
    if (sections.isEmpty) return;
    final compatible = _compatible;
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);

    await _running(_Task.save, () async {
      final repository = await ref.read(backupRepositoryProvider.future);
      final read = ref.read(ruleListReaderProvider);
      switch (await repository.collect(
        sections: sections,
        fetchedLists: compatible,
      )) {
        case Failure(:final failure):
          toasts.failure(failure, l10n);
        case Success(:final value) when compatible:
          // The original knows no lists, so each goes as the names it holds.
          final stored = readStoredPolicy(value);
          final policy = stored.copyWith(
            rules: await expandRuleLists(stored.rules, read),
          );
          if (!mounted) return;
          // Names from lists go without addresses, asking each of them would take an hour.
          final asked = stored.rules;
          final names = namesForOriginal(asked);
          // A wait worth naming: past one batch the lookups take seconds.
          if (names.length > resolveBatch) {
            toasts.info(l10n.splitRulesExportResolving(names.length));
          }
          final resolved = sections.contains(BackupSection.rules)
              ? await resolveNames(asked, ref.read(hostResolverProvider))
              : const <String, List<String>>{};
          if (!mounted) return;
          final backup = compatibleBackup(
            value,
            resolved: resolved,
            policy: policy,
          );
          final notes = [
            if (backup.serversLeftOut > 0)
              l10n.backupSavedServersLeftOut(backup.serversLeftOut),
            if (backup.jumpHostsLeftOut > 0)
              l10n.backupSavedJumpHosts(backup.jumpHostsLeftOut),
            if (backup.rulesLeftOut > 0)
              l10n.backupSavedRulesLeftOut(backup.rulesLeftOut),
            if (backup.awgSetsLeftOut > 0)
              l10n.backupSavedAwgSetsLeftOut(backup.awgSetsLeftOut),
          ];
          final json = backup.json;
          if (json == null) {
            toasts.error(
              l10n.backupNothingForOriginal,
              description: notes.isEmpty ? null : notes.join('\n'),
            );
            return;
          }
          final saved = await ref
              .read(fileExchangeProvider)
              .saveTextFile(fileName: 'AmneziaVPN.backup', text: json);
          final message = savedMessage(toasts, l10n, saved, l10n.backupSaved);
          if (message == null) return;
          if (notes.isEmpty) {
            toasts.success(message);
          } else {
            toasts.warning(message, description: notes.join('\n'));
          }
        case Success(:final value):
          final Uint8List file;
          switch (await sealBackup(value, passphrase: _passphrase.text)) {
            case Failure(:final failure):
              toasts.failure(failure, l10n);
              return;
            case Success(:final value):
              file = value;
          }
          final day = DateFormat('yyyy-MM-dd').format(DateTime.now());
          final saved = await ref
              .read(fileExchangeProvider)
              .saveFile(
                fileName: 'verqis-$day.$backupFileExtension',
                bytes: file,
                mimeType: 'application/octet-stream',
              );
          if (savedMessage(toasts, l10n, saved, l10n.backupSaved)
              case final message?) {
            toasts.success(message);
          }
      }
    });
  }

  /// Always wrapped: the storage may be read by others and the file carries SSH
  /// keys.
  Future<void> _upload() async {
    final passphrase = _passphrase.text;
    if (passphrase.isEmpty || _busy) return;
    final sections = {...BackupSection.values}.difference(_leftOut);
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final container = ProviderScope.containerOf(context, listen: false);
    await _running(_Task.upload, () async {
      final unknown = await container
          .read(webDavAccountControllerProvider.notifier)
          .unknownCopy();
      if (unknown != null && !await _replacesCopy(unknown, l10n, toasts)) {
        return;
      }
      final repository = await container.read(backupRepositoryProvider.future);
      switch (await repository.collect(sections: sections)) {
        case Failure(:final failure):
          toasts.failure(failure, l10n);
        case Success(:final value):
          final uploaded = switch (await sealBackup(
            value,
            passphrase: passphrase,
          )) {
            Failure(:final failure) => Result<void>.failure(failure),
            Success(value: final file) =>
              await container
                  .read(webDavAccountControllerProvider.notifier)
                  .upload(file),
          };

          switch (uploaded) {
            case Failure(:final failure):
              toasts.failure(failure, l10n);
            case Success():
              toasts.success(l10n.webDavUploaded);
              container.invalidate(webDavLastUploadProvider);
          }
      }
    });
  }

  /// Whether a copy this device knows nothing of may be replaced. Nobody is
  /// left to ask once the screen is gone, so the copy stays.
  Future<bool> _replacesCopy(
    DateTime writtenAt,
    AppLocalizations l10n,
    ToastQueue toasts,
  ) async {
    if (!mounted) {
      toasts.warning(l10n.webDavNotUploaded);
      return false;
    }
    // Nothing runs behind the question.
    setState(() => _task = null);
    final agreed = await showAppConfirm(
      context: context,
      title: l10n.webDavReplaceTitle,
      message: l10n.webDavReplaceMessage(_momentOf(context, writtenAt)),
      confirmLabel: l10n.backupModeReplace,
      danger: true,
    );
    if (agreed && mounted) setState(() => _task = _Task.upload);
    return agreed;
  }

  Future<void> _importFile() async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context);
    final file = await pickFile(
      ref,
      l10n,
      extensions: const [backupFileExtension, 'json'],
    );
    if (file == null || !mounted) return;
    await _read(file, (source: _Source.file, copy: null));
  }

  Future<void> _restoreFromStorage() async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final downloaded = await _running(
      _Task.download,
      () => ref.read(webDavAccountControllerProvider.notifier).download(),
    );
    if (!mounted) return;
    switch (downloaded) {
      case Failure(:final failure):
        toasts.failure(failure, l10n);
      case Success(:final value):
        await _read(value.bytes, (
          source: _Source.storage,
          copy: null,
        ), stored: value);
    }
  }

  Future<void> _read(
    Uint8List bytes,
    _Origin origin, {
    StoredCopy? stored,
  }) async {
    final file = await _running(_Task.open, () => BackupFile.read(bytes));
    if (mounted) await _show(file, origin, stored: stored);
  }

  /// A sealed file waits in its panel for the passphrase.
  Future<void> _show(
    BackupFile file,
    _Origin origin, {
    StoredCopy? stored,
  }) async {
    if (file.needsPassphrase) {
      setState(() => _reading = _Reading.sealed(origin, file, stored: stored));
      return;
    }
    await _open(file, '', origin, stored: stored);
  }

  Future<void> _openSealed(_Reading reading, String passphrase) async {
    final file = reading.file;
    if (file == null || _busy) return;
    await _open(file, passphrase, reading.origin, stored: reading.stored);
  }

  Future<void> _open(
    BackupFile file,
    String passphrase,
    _Origin origin, {
    StoredCopy? stored,
  }) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final decoded = await _running(
      _Task.open,
      () => file.open(passphrase: passphrase),
    );
    if (!mounted) return;
    switch (decoded) {
      case Failure(:final failure):
        toasts.failure(failure, l10n);
      case Success(:final value):
        setState(
          () => _reading = _Reading.opened(
            origin,
            value,
            describeBackup(value),
            stored: stored,
          ),
        );
    }
  }

  Future<void> _restore(_Reading reading, RestoreChoice choice) async {
    final entries = reading.entries;
    if (entries == null || _busy) return;
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final into = RuleGroup.named(importGroupName(context, l10n));
    final storage = ref.read(webDavAccountControllerProvider.notifier);

    await _running(_Task.restore, () async {
      final restored = await ref
          .read(backupRestoreProvider.notifier)
          .restore(entries, choice, into: into);
      if (mounted) unawaited(_readContents());
      switch (restored) {
        case Failure(:final failure):
          toasts.failure(failure, l10n);
        case Success(value: final skipped):
          if (mounted) setState(() => _reading = null);
          if (reading.stored case final StoredCopy copy) {
            await storage.restored(copy);
          }
          if (skipped == 0) {
            toasts.success(l10n.backupRestored);
          } else {
            toasts.warning(
              l10n.backupRestored,
              description: l10n.backupRestoredSkippedLaterFormat(skipped),
            );
          }
      }
    });
  }

  /// Deleted at once in one write, and the toast puts them back.
  Future<void> _deleteCopies(List<LocalCopy> copies) async {
    if (copies.isEmpty || _busy) return;
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final container = ProviderScope.containerOf(context, listen: false);
    final moments = {for (final copy in copies) copy.takenAt};
    setState(() {
      _selected = null;
      _hidden = {..._hidden, ...moments};
      if (moments.contains(_reading?.origin.copy)) _reading = null;
    });

    await _running(_Task.delete, () async {
      final repository = await ref.read(backupRepositoryProvider.future);
      final removed = await repository.deleteCopies(copies);
      container.invalidate(localCopiesProvider);
      await container.read(localCopiesProvider.future);
      if (mounted) {
        setState(() => _hidden = {..._hidden}..removeAll(moments));
      }
      switch (removed) {
        case Failure(:final failure):
          toasts.failure(failure, l10n);
        case Success():
          toasts.undoable(
            l10n.backupCopiesDeleted(copies.length),
            undoLabel: l10n.commonUndo,
            onUndo: () => unawaited(
              _putBack(container, repository, copies, l10n, toasts),
            ),
          );
      }
    });
  }

  /// Outlives the screen: the toast stays after it is left.
  static Future<void> _putBack(
    ProviderContainer container,
    BackupRepository repository,
    List<LocalCopy> copies,
    AppLocalizations l10n,
    ToastQueue toasts,
  ) async {
    final restored = await repository.putBackCopies(copies);
    container.invalidate(localCopiesProvider);
    if (restored case Failure(:final failure)) toasts.failure(failure, l10n);
  }
}

String _momentOf(BuildContext context, DateTime moment) =>
    DateFormat.yMMMd(Localizations.localeOf(context).toString())
        .add_Hm()
        .format(moment.toLocal());

/// When the newest copy was taken, here or in the storage, and how many each
/// place holds.
class _BackupStage extends ConsumerWidget {
  const _BackupStage({required this.copies});

  /// Null while they are read.
  final List<LocalCopy>? copies;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final account = ref.watch(webDavAccountControllerProvider).value;
    final lastUpload = ref.watch(webDavLastUploadProvider).value;
    final uploaded = switch (lastUpload) {
      Success(value: final DateTime written) => written,
      _ => null,
    };
    final local = copies?.firstOrNull?.takenAt;
    final newest = switch ((local, uploaded)) {
      (final DateTime here?, final DateTime there?) =>
        here.isAfter(there) ? here : there,
      (final DateTime here?, null) => here,
      (null, final DateTime there?) => there,
      (null, null) => null,
    };
    final count = copies?.length ?? 0;

    return AppStage(
      title: l10n.backupStageTitle,
      status: newest == null
          ? null
          : l10n.backupStatusLast(_momentOf(context, newest)),
      tone: newest == null ? AppStatusTone.neutral : AppStatusTone.good,
      child: AppEvenRow(
        children: [
          AppStageWell(
            icon: AppIcons.backup,
            title: l10n.backupCopiesCount(count),
            detail: l10n.backupOnDevice,
            tone: count == 0 ? AppStatusTone.neutral : AppStatusTone.good,
            fill: count / LocalCopies.kept,
            onTap: count == 0
                ? null
                : () => SettingAnchor.reveal(SettingLink.backupLocalCopies),
          ),
          AppStageWell(
            icon: AppIcons.webDav,
            title: switch ((account, lastUpload)) {
              (null, _) => l10n.webDavNotConnected,
              (_, Success(value: final DateTime written)) => DateFormat.MMMd(
                Localizations.localeOf(context).toString(),
              ).add_Hm().format(written.toLocal()),
              (_, Success(value: null)) => l10n.webDavWellEmpty,
              (_, Failure() || null) => l10n.webDavConnectedTitle,
            },
            detail: l10n.screenWebDav,
            tone: account != null && uploaded != null
                ? AppStatusTone.good
                : AppStatusTone.neutral,
            onTap: () => SettingAnchor.reveal(SettingLink.backupWebDav),
          ),
        ],
      ),
    );
  }
}

class _SaveGroup extends StatelessWidget {
  const _SaveGroup({
    required this.contents,
    required this.leftOut,
    required this.compatible,
    required this.passphrase,
    required this.busy,
    required this.saving,
    required this.onPart,
    required this.onCompatible,
    required this.onSave,
  });

  final Result<BackupContents>? contents;
  final Set<BackupSection> leftOut;
  final bool compatible;
  final TextEditingController passphrase;
  final bool busy;
  final bool saving;
  final void Function(BackupSection section, {required bool on}) onPart;
  final ValueChanged<bool> onCompatible;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final read = contents;
    final offered = switch (read) {
      Success(:final value) => sectionsIn(value),
      _ => const <BackupSection>[],
    };
    bool takes(BackupSection section) =>
        !compatible || compatibleSections.contains(section);
    final chosen = [
      for (final section in offered)
        if (!leftOut.contains(section) && takes(section)) section,
    ];

    return AppSection(
      label: l10n.backupSaveSection,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          AppBanner(
            kind: AppMessageKind.warning,
            title: l10n.backupWarningTitle,
            message: l10n.backupWarningMessage,
          ),
          SizedBox(height: spacing.sm),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                BackupModePicker(
                  modes: [
                    (
                      value: false,
                      label: l10n.backupFormatOwn,
                      icon: AppIcons.protocol,
                      description: l10n.backupFormatOwnMessage,
                    ),
                    (
                      value: true,
                      label: l10n.backupExportCompatible,
                      icon: AppIcons.exportConfig,
                      description: l10n.backupExportCompatibleMessage,
                    ),
                  ],
                  value: compatible,
                  onChanged: busy ? null : onCompatible,
                ),
                SizedBox(height: spacing.md),
                switch (read) {
                  null => const Center(child: CircularProgressIndicator()),
                  Failure(:final failure) => AppBanner(
                    kind: AppMessageKind.error,
                    message: failure.localized(l10n),
                  ),
                  Success() when offered.isEmpty => AppHint(
                    title: l10n.backupNothingToSave,
                  ),
                  Success(:final value) => BackupPartList(
                    parts: [
                      for (final section in offered)
                        (
                          icon: sectionIcon(section),
                          title: sectionLabel(l10n, section, value),
                          value: chosen.contains(section),
                          onChanged: busy || !takes(section)
                              ? null
                              : (on) => onPart(section, on: on),
                        ),
                    ],
                  ),
                },
                AppReveal(
                  child: compatible
                      ? null
                      : Padding(
                          padding: EdgeInsets.only(top: spacing.md),
                          child: _PassphraseField(passphrase: passphrase),
                        ),
                ),
                SizedBox(height: spacing.lg),
                AppButton(
                  label: l10n.backupExport,
                  icon: AppIcons.exportConfig,
                  expand: true,
                  loading: saving,
                  onPressed: busy || chosen.isEmpty ? null : onSave,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PassphraseField extends StatelessWidget {
  const _PassphraseField({required this.passphrase});

  final TextEditingController passphrase;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AppTextField(
      controller: passphrase,
      header: l10n.backupPassphrase,
      helper: l10n.backupPassphraseHelper,
      obscureText: true,
    );
  }
}

class _RestoreGroup extends StatelessWidget {
  const _RestoreGroup({
    required this.opens,
    required this.busy,
    required this.opening,
    required this.onPick,
    required this.panel,
  });

  final bool opens;
  final bool busy;
  final bool opening;
  final VoidCallback onPick;
  final Widget? panel;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final open = panel;
    return AppSection(
      label: l10n.backupRestoreTitle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (opens)
            AppButton(
              label: l10n.backupImport,
              icon: AppIcons.file,
              variant: AppButtonVariant.tonal,
              expand: true,
              loading: opening && open == null,
              onPressed: busy ? null : onPick,
            ),
          AppReveal(
            child: open == null
                ? null
                : Padding(
                    padding: EdgeInsets.only(top: context.spacing.sm),
                    child: AppCard(child: open),
                  ),
          ),
        ],
      ),
    );
  }
}

class _CopiesGroup extends ConsumerWidget {
  const _CopiesGroup({
    required this.copies,
    required this.selected,
    required this.busy,
    required this.open,
    required this.panel,
    required this.onTap,
    required this.onSelect,
  });

  /// Null while they are read or could not be.
  final List<LocalCopy>? copies;
  final Set<DateTime>? selected;
  final bool busy;

  /// The copy whose restore is unfolded.
  final DateTime? open;
  final Widget? Function(LocalCopy copy) panel;
  final ValueChanged<LocalCopy> onTap;

  /// Enters selection mode with the copy picked, or with none.
  final ValueChanged<LocalCopy?> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final listed = copies;
    final picking = selected;

    return AppSection(
      label: l10n.backupCopiesTitle,
      action: picking != null || listed == null || listed.isEmpty
          ? null
          : AppButton(
              label: l10n.backupCopiesSelect,
              icon: AppIcons.check,
              variant: AppButtonVariant.text,
              onPressed: busy ? null : () => onSelect(null),
            ),
      child: switch (ref.watch(localCopiesProvider).value) {
        null => const SizedBox.shrink(),
        Failure(:final failure) => AppBanner(
          kind: AppMessageKind.error,
          message: failure.localized(l10n),
        ),
        Success() => AppCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final copy in listed ?? const <LocalCopy>[])
                _CopyRow(
                  copy: copy,
                  picked: picking?.contains(copy.takenAt),
                  unfolded: open == copy.takenAt,
                  panel: panel(copy),
                  onTap: busy && picking == null ? null : () => onTap(copy),
                  onLongPress: picking != null || busy
                      ? null
                      : () => onSelect(copy),
                ),
            ],
          ),
        ),
      },
    );
  }
}

class _CopyRow extends StatelessWidget {
  const _CopyRow({
    required this.copy,
    required this.picked,
    required this.unfolded,
    required this.panel,
    required this.onTap,
    required this.onLongPress,
  });

  final LocalCopy copy;

  /// Null outside selection mode.
  final bool? picked;
  final bool unfolded;
  final Widget? panel;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tap = onTap;
    final tile = AppListTile(
      title: _momentOf(context, copy.takenAt),
      subtitle: switch ((copy.reason, copy.subject)) {
        (LocalCopyReason.serverDeleted, final String name) =>
          l10n.backupCopyServerDeleted(name),
        (LocalCopyReason.serverDeleted, null) =>
          l10n.backupCopyServerDeletedUnnamed,
        (LocalCopyReason.restoreReplaced, _) => l10n.backupCopyRestoreReplaced,
        (LocalCopyReason.beforeReset, _) => l10n.backupCopyBeforeReset,
        (LocalCopyReason.subscriptionTrimmed, final name?) =>
          l10n.backupCopySubscriptionTrimmed(name),
        (LocalCopyReason.subscriptionTrimmed, null) =>
          l10n.backupCopyServerDeletedUnnamed,
      },
      subtitlePrivacy: switch ((copy.reason, copy.subject)) {
        (_, null) => null,
        (LocalCopyReason.subscriptionTrimmed, _) =>
          PrivacyCategory.subscriptionNames,
        _ => PrivacyCategory.names,
      },
      onTap: tap,
      onLongPress: onLongPress,
      trailing: switch (picked) {
        final bool on => AppCheckbox(
          value: on,
          onChanged: tap == null ? null : (_) => tap(),
          label: null,
        ),
        null => Icon(
          unfolded ? AppIcons.collapse : AppIcons.expand,
          size: AppIconSize.md,
          color: context.colors.textMuted,
        ),
      },
    );
    final open = panel;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (picked case final bool on)
          Semantics(checked: on, child: tile)
        else
          Semantics(expanded: unfolded, child: tile),
        AppReveal(
          child: open == null
              ? null
              : Padding(
                  padding: EdgeInsets.fromLTRB(
                    context.spacing.lg,
                    0,
                    context.spacing.lg,
                    context.spacing.lg,
                  ),
                  child: open,
                ),
        ),
      ],
    );
  }
}

class _WebDavGroup extends ConsumerWidget {
  const _WebDavGroup({
    required this.passphrase,
    required this.asksPassphrase,
    required this.busy,
    required this.task,
    required this.onUpload,
    required this.onRestore,
    required this.panel,
  });

  final TextEditingController passphrase;

  /// The original's format hides the field above, and a storage copy is ours.
  final bool asksPassphrase;
  final bool busy;
  final _Task? task;
  final VoidCallback onUpload;
  final VoidCallback onRestore;
  final Widget? panel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final account = ref.watch(webDavAccountControllerProvider).value;
    final open = panel;

    return AppSection(
      label: l10n.screenWebDav,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          AppCard(
            padding: EdgeInsets.zero,
            child: AppNavigationTile(
              title: account == null
                  ? l10n.webDavNotConnected
                  : l10n.webDavConnectedTitle,
              subtitle: switch (account) {
                null => l10n.webDavNotConnectedHint,
                WebDavAccount(:final folder) => '${folder.host}${folder.path}',
              },
              subtitlePrivacy: account == null
                  ? null
                  : PrivacyCategory.addresses,
              icon: AppIcons.webDav,
              onTap: () =>
                  GoRouter.of(context).openSetting(SettingLink.backupWebDav),
            ),
          ),
          if (account != null) ...[
            SizedBox(height: spacing.md),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: passphrase,
              builder: (context, typed, _) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (asksPassphrase) ...[
                    _PassphraseField(passphrase: passphrase),
                    SizedBox(height: spacing.md),
                  ],
                  AppButton(
                    label: l10n.webDavUpload,
                    icon: AppIcons.upload,
                    variant: AppButtonVariant.tonal,
                    expand: true,
                    loading: task == _Task.upload,
                    onPressed: busy || typed.text.isEmpty ? null : onUpload,
                  ),
                  if (typed.text.isEmpty)
                    AppHint(title: l10n.webDavPassphraseRequired),
                ],
              ),
            ),
            SizedBox(height: spacing.sm),
            AppButton(
              label: l10n.webDavRestore,
              icon: AppIcons.download,
              variant: AppButtonVariant.tonal,
              expand: true,
              loading: task == _Task.download,
              onPressed: busy ? null : onRestore,
            ),
            AppReveal(
              child: open == null
                  ? null
                  : Padding(
                      padding: EdgeInsets.only(top: spacing.sm),
                      child: AppCard(child: open),
                    ),
            ),
          ],
        ],
      ),
    );
  }
}
