import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/desktop/desktop_providers.dart';
import '../../app/desktop/desktop_shell.dart';
import '../../app/preferences.dart';
import '../../app/setting_links.dart';
import '../../app/theme/theme_providers.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../data/backup/backup_repository.dart';
import '../../data/platform/platform_providers.dart';
import '../../data/storage/chosen_file_store.dart';
import '../../data/storage/storage_providers.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_hold_button.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/setting_anchor.dart';
import '../home/connection_fallback_providers.dart';
import '../../core/logging/app_logger.dart';
import '../../data/tunnel/tunnel_channel_provider.dart';
import 'settings_providers.dart';
import 'backup_parts.dart';
import 'section_reset_providers.dart';
import 'widget_look_providers.dart';

const AppLogger _logger = AppLogger('reset');

/// Before the local data: the platform keeps a copy it would raise by itself.
/// False when it kept some.
Future<bool> _forgetPlatformSession(WidgetRef ref) =>
    ref.read(connectionFallbackControllerProvider.notifier).forgetSession();

/// False when something stayed behind. Running it again removes the rest.
Future<bool> _wipeApplicationData(WidgetRef ref) async {
  // Before the preferences: turning logs off writes into them.
  final logsGone = await _dropLogs(ref);
  final wiped = await (await ref.read(appResetProvider.future)).run();
  return wiped && logsGone;
}

/// Off first, or the tunnel writes its log again before the application quits.
Future<bool> _dropLogs(WidgetRef ref) async {
  AppLogger.clearRecent();
  final channel = ref.read(tunnelChannelProvider);
  try {
    await channel.setSaveLogs(
      enabled: false,
      until: null,
      sizeLimit: ref.read(logSizeLimitControllerProvider).bytes,
    );
    await channel.clearLogs();
    return true;
  } on AppFailure catch (failure, stackTrace) {
    _logger.warning('The logs were not cleared', failure, stackTrace);
    return false;
  }
}

/// The application exits after a reset, so memory state is not written back
/// over the empty storage.
Future<void> _quitAfterReset(WidgetRef ref) async {
  await resetWidgetTransparency(ref.read(systemChannelProvider));
  if (isDesktopShellSupported) {
    await quitDesktop(
      ref.read(desktopWindowProvider),
      ref.read(desktopTrayProvider),
    );
    return;
  }
  await SystemNavigator.pop();
}

enum ResetSection {
  rules(BackupSection.rules),
  apps(BackupSection.apps),
  dns(BackupSection.dns),
  killSwitch(BackupSection.killSwitch),
  profiles(BackupSection.profiles),
  trustedNetworks(BackupSection.trustedNetworks),

  /// Read by dozens of controllers and copied to the service and the engine.
  settings(null);

  const ResetSection(this.backup);

  final BackupSection? backup;

  String label(AppLocalizations l10n) => switch (this) {
    rules => l10n.resetSectionRules,
    apps => l10n.resetSectionApps,
    dns => l10n.importSectionDns,
    killSwitch => l10n.importSectionKillSwitch,
    profiles => l10n.resetSectionProfiles,
    trustedNetworks => l10n.resetSectionTrustedNetworks,
    settings => l10n.resetSectionSettings,
  };

  IconData get icon => switch (backup) {
    final BackupSection section => sectionIcon(section),
    null => AppIcons.settings,
  };
}

/// What a reset by section has written so far, and why it stopped.
typedef _SectionsOutcome = ({
  Set<ResetSection> done,
  Set<ResetSection> left,
  AppFailure? failure,
});

/// One attempt at what [after] left of [chosen], or at all of it. Servers,
/// their keys and subscriptions are never among them. With nothing left it
/// finishes with a toast, or closes the application once settings are wiped.
Future<_SectionsOutcome> _resetSectionsOf(
  WidgetRef ref,
  AppLocalizations l10n,
  Set<ResetSection> chosen, {
  _SectionsOutcome? after,
}) async {
  final toasts = ref.read(toastQueueProvider.notifier);
  final closes = chosen.contains(ResetSection.settings);
  if (closes && after == null) {
    await ref.read(connectionFallbackControllerProvider.notifier).disconnect();
  }
  final done = {...?after?.done};
  // The copy kept before the first attempt covers a retry too.
  final (:reset, :failure) = await ref
      .read(sectionResetProvider.notifier)
      .reset({
        for (final section in chosen)
          if (!done.contains(section)) ?section.backup,
      }, copyFirst: after == null);
  done.addAll(chosen.where((section) => reset.contains(section.backup)));
  if (failure != null) {
    return (done: done, left: chosen.difference(done), failure: failure);
  }

  if (!closes) {
    toasts.success(l10n.settingsResetSectionsDone);
  } else {
    final preferences = ref.read(sharedPreferencesProvider);
    for (final key in resettablePreferenceKeys) {
      await preferences.remove(key);
    }
    for (final name in chosenFileNames) {
      await SupportFileStore(name).delete();
    }
    await _quitAfterReset(ref);
  }
  return (done: chosen, left: const <ResetSection>{}, failure: null);
}

/// What the full reset could not finish. The application stays open until
/// the screen is left with data half wiped.
typedef _Leftover = ({bool complete, bool forgotten});

enum _Task { sections, everything }

/// Both resets of the application screen: the sections unfold in place, and
/// each reset fires only once held.
class ResetGroup extends ConsumerStatefulWidget {
  const ResetGroup({super.key});

  @override
  ConsumerState<ResetGroup> createState() => _ResetGroupState();
}

class _ResetGroupState extends ConsumerState<ResetGroup> {
  bool _unfolded = false;
  final Set<ResetSection> _ticked = {};
  _Task? _task;

  /// The last attempt at the sections, while it stopped short.
  _SectionsOutcome? _stopped;

  _Leftover? _leftover;

  bool get _busy => _task != null;

  Future<void> _running(_Task task, Future<void> Function() work) async {
    setState(() => _task = task);
    try {
      await work();
    } finally {
      if (mounted) setState(() => _task = null);
    }
  }

  /// Folding away a reset that stopped short gives it up, as closing its
  /// question did.
  void _fold() => setState(() {
    _unfolded = !_unfolded;
    _stopped = null;
  });

  Future<void> _resetSections() async {
    if (_busy || _ticked.isEmpty) return;
    final l10n = AppLocalizations.of(context);
    final stopped = _stopped;
    final chosen = stopped == null
        ? {..._ticked}
        : {...stopped.done, ...stopped.left};
    await _running(_Task.sections, () async {
      final outcome = await _resetSectionsOf(ref, l10n, chosen, after: stopped);
      if (!mounted) return;
      setState(() {
        if (outcome.failure == null) {
          _stopped = null;
          _ticked.clear();
          _unfolded = false;
        } else {
          _stopped = outcome;
        }
      });
    });
  }

  Future<void> _resetEverything() async {
    if (_busy) return;
    await _running(_Task.everything, () async {
      final forgotten =
          _leftover?.forgotten ?? await _forgetPlatformSession(ref);
      final complete = await _wipeApplicationData(ref);
      if (complete && forgotten) {
        await _quitAfterReset(ref);
        return;
      }
      if (mounted) {
        setState(() => _leftover = (complete: complete, forgotten: forgotten));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final leftover = _leftover;

    return PopScope(
      canPop: leftover == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _leftover != null && !_busy) {
          unawaited(_quitAfterReset(ref));
        }
      },
      child: AppSection(
        label: l10n.applicationSectionReset,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            AppCard(
              padding: EdgeInsets.zero,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Semantics(
                    expanded: _unfolded,
                    child: AppListTile(
                      title: l10n.settingsResetSections,
                      subtitle: l10n.settingsResetSectionsSubtitle,
                      icon: AppIcons.refresh,
                      trailing: Icon(
                        _unfolded ? AppIcons.collapse : AppIcons.expand,
                        size: AppIconSize.md,
                        color: context.colors.textMuted,
                      ),
                      onTap: _busy ? null : _fold,
                    ),
                  ),
                  AppReveal(
                    child: _unfolded
                        ? Padding(
                            padding: EdgeInsets.fromLTRB(
                              spacing.lg,
                              0,
                              spacing.lg,
                              spacing.lg,
                            ),
                            child: _SectionsPanel(
                              ticked: _ticked,
                              stopped: _stopped,
                              busy: _busy,
                              resetting: _task == _Task.sections,
                              onTick: (section, {required bool on}) => setState(
                                () => on
                                    ? _ticked.add(section)
                                    : _ticked.remove(section),
                              ),
                              onReset: () => unawaited(_resetSections()),
                            ),
                          )
                        : null,
                  ),
                ],
              ),
            ),
            SizedBox(height: spacing.md),
            SettingAnchor(
              link: SettingLink.applicationReset,
              child: AppHoldButton(
                label: l10n.settingsApplicationReset,
                icon: AppIcons.delete,
                confirmTitle: l10n.settingsResetTitle,
                confirmMessage: l10n.settingsResetMessage,
                loading: _task == _Task.everything && leftover == null,
                onConfirmed: _busy || leftover != null
                    ? null
                    : () => unawaited(_resetEverything()),
              ),
            ),
            SizedBox(height: spacing.xs),
            AppHint(title: l10n.settingsResetMessage),
            AppReveal(
              child: leftover == null
                  ? null
                  : Padding(
                      padding: EdgeInsets.only(top: spacing.sm),
                      child: _Leftovers(
                        leftover: leftover,
                        busy: _busy,
                        onRetry: () => unawaited(_resetEverything()),
                        onQuit: () => unawaited(_quitAfterReset(ref)),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionsPanel extends StatelessWidget {
  const _SectionsPanel({
    required this.ticked,
    required this.stopped,
    required this.busy,
    required this.resetting,
    required this.onTick,
    required this.onReset,
  });

  final Set<ResetSection> ticked;
  final _SectionsOutcome? stopped;
  final bool busy;
  final bool resetting;
  final void Function(ResetSection section, {required bool on}) onTick;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final halted = stopped;
    String listed(Set<ResetSection> sections) => [
      for (final section in ResetSection.values)
        if (sections.contains(section)) section.label(l10n),
    ].join(', ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppToggleGrid(
          children: [
            for (final section in ResetSection.values)
              AppToggleTile(
                icon: section.icon,
                title: section.label(l10n),
                value: ticked.contains(section),
                // The sections of a retry are the ones that stopped it.
                onChanged: busy || halted != null
                    ? null
                    : (on) => onTick(section, on: on),
              ),
          ],
        ),
        AppReveal(
          child: switch (halted) {
            (:final done, :final left, failure: final AppFailure failure) =>
              Padding(
                padding: EdgeInsets.only(top: spacing.md),
                child: AppBanner(
                  kind: AppMessageKind.error,
                  title: l10n.resetSectionsIncomplete,
                  message: [
                    failure.localized(l10n),
                    if (done.isNotEmpty)
                      l10n.resetSectionsWrittenList(listed(done)),
                    l10n.resetSectionsLeftList(listed(left)),
                  ].join('\n'),
                  action: AppButton(
                    label: l10n.commonRetry,
                    variant: AppButtonVariant.text,
                    loading: busy,
                    onPressed: busy ? null : onReset,
                  ),
                ),
              ),
            _ => null,
          },
        ),
        if (halted == null) ...[
          SizedBox(height: spacing.md),
          AppHoldButton(
            label: l10n.settingsResetSectionsConfirm,
            icon: AppIcons.refresh,
            confirmTitle: l10n.settingsResetSections,
            confirmMessage: l10n.settingsResetSectionsMessage,
            loading: resetting,
            onConfirmed: busy || ticked.isEmpty ? null : onReset,
          ),
        ],
        SizedBox(height: spacing.xs),
        AppHint(title: l10n.settingsResetSectionsMessage),
      ],
    );
  }
}

/// What the full reset left on the device, and the way on from there.
class _Leftovers extends StatelessWidget {
  const _Leftovers({
    required this.leftover,
    required this.busy,
    required this.onRetry,
    required this.onQuit,
  });

  final _Leftover leftover;
  final bool busy;
  final VoidCallback onRetry;
  final VoidCallback onQuit;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final quit = AppButton(
      label: l10n.settingsResetQuit,
      variant: AppButtonVariant.text,
      onPressed: busy ? null : onQuit,
    );
    if (leftover.complete) {
      return AppBanner(
        kind: AppMessageKind.warning,
        message: l10n.settingsResetSessionKept,
        action: quit,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppBanner(
          kind: AppMessageKind.error,
          message: [
            l10n.settingsResetIncomplete,
            if (!leftover.forgotten) l10n.settingsResetSessionKept,
          ].join('\n\n'),
          action: AppButton(
            label: l10n.commonRetry,
            variant: AppButtonVariant.text,
            loading: busy,
            onPressed: busy ? null : onRetry,
          ),
        ),
        Align(alignment: AlignmentDirectional.centerEnd, child: quit),
      ],
    );
  }
}
