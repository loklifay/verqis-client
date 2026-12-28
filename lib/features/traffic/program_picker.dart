import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/platform/host_capabilities.dart';
import '../../data/platform/system_channel.dart';
import '../../data/share/share_providers.dart';
import '../../data/traffic/program_path.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_segmented.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/search_field.dart';
import '../settings/privacy_providers.dart';
import 'apps_providers.dart';
import 'installed_app_row.dart';

/// The «+» of a list of programs, [folders] among them where asked. [listed]
/// is the list [add] extends, which a repeat is told against. Without
/// [follows] a folder is only pointed at, and nothing is said of its rule.
List<AppMenuItem> programAddItems(
  BuildContext context,
  WidgetRef ref, {
  required List<String> listed,
  required Future<void> Function(String path) add,
  bool enabled = true,
  bool folders = false,
  bool follows = true,
}) {
  final l10n = AppLocalizations.of(context);
  return [
    AppMenuItem(
      label: l10n.appSplitChooseInstalled,
      icon: AppIcons.application,
      enabled: enabled,
      onSelected: () => unawaited(() async {
        final picked = await pickInstalledProgram(
          context: context,
          chosen: listed.toSet(),
        );
        if (picked != null) await add(picked);
      }()),
    ),
    // For a program found neither in Start, the registry nor what is running.
    AppMenuItem(
      label: l10n.appSplitAddProgram,
      icon: AppIcons.file,
      enabled: enabled,
      onSelected: () => unawaited(() async {
        final picked = await ref
            .read(fileExchangeProvider)
            .pickFilePath(
              extensions: appSplitHasDriver ? const ['exe'] : const [],
            );
        if (picked == null || !context.mounted) return;
        if (listed.contains(picked)) {
          ref
              .read(toastQueueProvider.notifier)
              .info(l10n.appSplitProgramExists);
          return;
        }
        await add(picked);
      }()),
    ),
    if (folders)
      AppMenuItem(
        label: l10n.appSplitAddFolder,
        icon: AppIcons.programFolder,
        enabled: enabled,
        onSelected: () => unawaited(() async {
          final picked = await ref.read(fileExchangeProvider).pickFolderPath();
          if (picked == null || !context.mounted) return;
          final entry = programFolderEntry(picked);
          final toasts = ref.read(toastQueueProvider.notifier);
          if (listed.contains(entry)) {
            toasts.info(l10n.appSplitFolderExists);
            return;
          }
          await add(entry);
          if (follows) toasts.info(l10n.appSplitFolderAdded);
        }()),
      ),
  ];
}

/// A path to an executable, or a package on Android, which has no running
/// list to offer. Null when dismissed.
Future<String?> pickInstalledProgram({
  required BuildContext context,
  Set<String> chosen = const {},
  bool running = true,
}) => showAppSheet<String>(
  context: context,
  title: AppLocalizations.of(context).appSplitChooseInstalled,
  scrolls: false,
  builder: (context) => _ProgramPicker(chosen: chosen, running: running),
);

class _ProgramPicker extends ConsumerStatefulWidget {
  const _ProgramPicker({required this.chosen, required this.running});

  final Set<String> chosen;
  final bool running;

  @override
  ConsumerState<_ProgramPicker> createState() => _ProgramPickerState();
}

/// Two lists: the installed list misses unpacked programs, the running one
/// misses closed ones and is the only home of a launcher's helper executable.
enum _Source { installed, running }

class _ProgramPickerState extends ConsumerState<_ProgramPicker> {
  String _query = '';
  _Source _source = _Source.installed;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final programs = switch (_source) {
      _Source.installed => ref.watch(installedAppsProvider),
      _Source.running => ref.watch(runningProgramsProvider),
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: spacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.running) ...[
                AppSegmented<_Source>(
                  value: _source,
                  onChanged: (value) => setState(() => _source = value),
                  segments: [
                    AppSegment(
                      value: _Source.installed,
                      label: l10n.appSplitInstalled,
                    ),
                    AppSegment(
                      value: _Source.running,
                      label: l10n.appSplitRunning,
                    ),
                  ],
                ),
                SizedBox(height: spacing.md),
              ],
              Row(
                children: [
                  Expanded(
                    child: SearchField(
                      hint: l10n.splitSearch,
                      onQuery: (value) => setState(() => _query = value),
                    ),
                  ),
                  AppIconButton(
                    icon: AppIcons.reconnect,
                    tooltip: l10n.appSplitRefresh,
                    onPressed: () => ref.invalidate(
                      _source == _Source.installed
                          ? installedAppsProvider
                          : runningProgramsProvider,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        SizedBox(height: spacing.md),
        Expanded(
          child: switch (programs) {
            // Empty data means the service did not answer.
            AsyncData(value: final value)
                when value.isEmpty && _source == _Source.running =>
              AppEmptyState(
                icon: AppIcons.application,
                title: l10n.appSplitRunningUnavailable,
                message: l10n.appSplitRunningUnavailableMessage,
              ),
            AsyncData(:final value) => _Results(
              apps: viewApps(
                value,
                query: _query,
                chosen: widget.chosen,
                shown: AppsShown.rest,
                showSystem: true,
              ),
              onPick: (path) => Navigator.of(context).pop(path),
            ),
            AsyncError() => AppEmptyState(
              icon: AppIcons.application,
              title: l10n.commonNothingFound,
              message: l10n.appSplitInstalledUnavailable,
            ),
            _ => const AppProgress(),
          },
        ),
      ],
    );
  }
}

class _Results extends StatelessWidget {
  const _Results({required this.apps, required this.onPick});

  final List<InstalledApp> apps;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    if (apps.isEmpty) {
      return AppEmptyState(
        icon: AppIcons.application,
        title: AppLocalizations.of(context).commonNothingFound,
      );
    }
    return ListView.builder(
      itemCount: apps.length,
      itemBuilder: (context, index) => InstalledAppRow(
        app: apps[index],
        onTap: () => onPick(apps[index].packageName),
        subtitlePrivacy: PrivacyCategory.rules,
      ),
    );
  }
}
