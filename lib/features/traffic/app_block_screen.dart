import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../app/setting_links.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../data/platform/host_capabilities.dart';
import '../../data/platform/platform_providers.dart';
import '../../data/traffic/program_path.dart';
import '../../data/traffic/rule_translation.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_drag.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/setting_anchor.dart';
import '../servers/servers_providers.dart';
import 'app_groups.dart';
import 'app_list_actions.dart';
import 'app_picker.dart';
import 'apps_providers.dart';
import 'program_picker.dart';
import 'program_row.dart';
import 'traffic_providers.dart';

/// Apps with no network at all while a session is up. A blocked app is in
/// neither list of the split.
class AppBlockScreen extends ConsumerWidget {
  const AppBlockScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final onDesktop = ref.watch(onDesktopHostProvider);
    final policy =
        ref.watch(editedTrafficPolicyProvider) ?? TrafficPolicy.empty;
    final controller = ref.read(trafficPolicyControllerProvider.notifier);
    final opens = ref.watch(deviceTraitsControllerProvider).opensDocuments;
    final blocked = onDesktop
        ? policy.blockedAppPaths
        : policy.blockedAppPackages;
    final pauses = ref.watch(blockedAppPausesNowProvider);
    if (!onDesktop) ref.watch(newAppsIntakeProvider);

    return AppScreen(
      title: l10n.screenAppBlock,
      wide: true,
      actions: [
        if (appTrafficSupported)
          AppScreenAction(
            icon: AppIcons.appMonitor,
            tooltip: l10n.appMonitorTitle,
            onPressed: () => unawaited(context.push(AppRoutes.appMonitor)),
          ),
      ],
      menu: [
        if (opens)
          AppMenuItem(
            label: l10n.appListImport,
            icon: AppIcons.file,
            onSelected: () => unawaited(
              importAppList(context, ref, kind: AppListKind.blocked),
            ),
          ),
        AppMenuItem(
          label: l10n.appListExport,
          icon: AppIcons.exportConfig,
          onSelected: () =>
              unawaited(exportAppList(context, ref, kind: AppListKind.blocked)),
        ),
        AppMenuItem(
          label: l10n.commonShare,
          icon: AppIcons.share,
          onSelected: () => unawaited(
            exportAppList(context, ref, share: true, kind: AppListKind.blocked),
          ),
        ),
      ],
      create: [
        if (onDesktop) ...[
          ...programAddItems(
            context,
            ref,
            listed: blocked,
            add: (path) async {
              await controller.editBlockedAppPaths((paths) => [...paths, path]);
            },
            folders: true,
          ),
          const AppMenuDivider(),
        ],
        appGroupAddItem(context, ref),
      ],
      edgeToEdge: (context, column, end) {
        final header = _Header(onDesktop: onDesktop);
        if (!onDesktop) {
          final grouped = policy.appsByGroup(blocked);
          final held = policy.appGroupOf.values.toSet();
          return AppPicker(
            padding: column + end,
            namesSharedUid: true,
            selected: blocked,
            onToggled: (package, {required checked}) => unawaited(
              controller.editBlockedAppPackages(
                (packages) =>
                    withAppToggled(packages, package, checked: checked),
              ),
            ),
            header: header,
            rowMenu: (package) => [
              if (blocked.contains(package)) ...[
                _pauseItem(l10n, controller, package, pauses),
                const AppMenuDivider(),
                ..._networkItems(
                  l10n,
                  policy.blockedAppNetworks[package],
                  (network) => unawaited(
                    controller.setBlockedAppNetwork(package, network),
                  ),
                ),
                const AppMenuDivider(),
              ],
              ...appRowMenu(context, ref, package, onDesktop: false),
            ],
            noteOf: (package) =>
                policy.appPackages.contains(package) &&
                    !blocked.contains(package)
                ? l10n.appBlockChosenForSplit
                : _pausedLabel(context, pauses[package]) ??
                      _networkLabel(l10n, policy.blockedAppNetworks[package]) ??
                      (policy.newlyBlockedApps.contains(package)
                          ? l10n.appBlockNewApp
                          : null),
            sections: [
              for (final group in policy.appGroups)
                if (grouped[group.id] ??
                        (held.contains(group.id) ? null : const <String>{})
                    case final members?)
                  AppPickerSection(
                    members: members,
                    build: (context, rows, narrowed) => AppGroupCard(
                      key: ValueKey(group.id),
                      group: group,
                      count: members.length,
                      rows: rows,
                      onDesktop: false,
                      unfolded: narrowed,
                    ),
                  ),
            ],
            onFileOut: (packages) => dropApps(
              context,
              ref,
              packages,
              into: null,
              onDesktop: false,
              move: (controller) =>
                  controller.fileApps(packages.toSet(), null, onDesktop: false),
            ),
          );
        }
        return _ProgramList(
          header: header,
          column: column,
          end: end,
          policy: policy,
          pauses: pauses,
        );
      },
    );
  }
}

AppMenuItem _pauseItem(
  AppLocalizations l10n,
  TrafficPolicyController controller,
  String app,
  Map<String, DateTime> pauses,
) {
  final paused = pauses.containsKey(app);
  return AppMenuItem(
    label: paused ? l10n.appBlockResume : l10n.appBlockPause,
    onSelected: () =>
        unawaited(controller.pauseBlockedApp(app, paused: !paused)),
  );
}

String? _pausedLabel(BuildContext context, DateTime? until) {
  if (until == null) return null;
  final time = MaterialLocalizations.of(context)
      .formatTimeOfDay(TimeOfDay.fromDateTime(until.toLocal()));
  return AppLocalizations.of(context).appBlockPausedUntil(time);
}

List<AppMenuItem> _networkItems(
  AppLocalizations l10n,
  AppBlockNetwork? current,
  void Function(AppBlockNetwork? network) onChosen,
) => [
  for (final network in [null, ...AppBlockNetwork.values])
    AppMenuItem(
      label: _networkLabel(l10n, network) ?? l10n.appBlockOnAnyNetwork,
      checked: network == current,
      onSelected: () => onChosen(network),
    ),
];

/// Null for an app kept off every network, which is what the screen is about.
String? _networkLabel(AppLocalizations l10n, AppBlockNetwork? network) =>
    switch (network) {
      null => null,
      AppBlockNetwork.cellular => l10n.appBlockOnCellular,
      AppBlockNetwork.wifi => l10n.appBlockOnWifi,
    };

class _Header extends ConsumerWidget {
  const _Header({required this.onDesktop});

  final bool onDesktop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final protocol = ref.watch(activeProtocolProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (protocol != null && !blocksApps(protocol, onDesktop: onDesktop))
          Padding(
            padding: EdgeInsets.only(bottom: spacing.md),
            child: AppBanner(
              kind: AppMessageKind.warning,
              message: l10n.appBlockProtocolUnsupported,
            ),
          ),
        if (!onDesktop) ...[
          const _NewApps(),
          SizedBox(height: spacing.md),
          const _Notify(),
          SizedBox(height: spacing.md),
        ],
        // A cgroup takes a program's children with it, an application ID is one file.
        if (onDesktop && appSplitHasDriver) ...[
          AppHint(title: l10n.appBlockChildProcesses),
          SizedBox(height: spacing.md),
        ],
      ],
    );
  }
}

class _NewApps extends ConsumerWidget {
  const _NewApps();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final policy = ref.watch(editedTrafficPolicyProvider);
    final blocking = policy?.blockNewAppsSince != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingAnchor(
          link: SettingLink.splitTunnelingBlockedAppsNew,
          child: AppCard(
            padding: EdgeInsets.zero,
            child: AppSwitchTile(
              icon: AppIcons.blockNewApps,
              title: l10n.appBlockNewApps,
              value: blocking,
              onChanged: policy == null
                  ? null
                  : (value) => unawaited(
                      ref
                          .read(trafficPolicyControllerProvider.notifier)
                          .setNewAppsBlocked(blocked: value),
                    ),
            ),
          ),
        ),
        if (blocking && policy!.appsOnlyListed(onDesktop: false))
          Padding(
            padding: EdgeInsets.only(top: context.spacing.md),
            child: AppBanner(
              kind: AppMessageKind.warning,
              message: l10n.appBlockNewAppsOnlyListed,
            ),
          ),
      ],
    );
  }
}

class _Notify extends ConsumerWidget {
  const _Notify();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final policy = ref.watch(editedTrafficPolicyProvider);
    return SettingAnchor(
      link: SettingLink.splitTunnelingBlockedAppsNotify,
      child: AppCard(
        padding: EdgeInsets.zero,
        child: AppSwitchTile(
          icon: AppIcons.blockedAppNotify,
          title: l10n.appBlockNotify,
          subtitle: l10n.appBlockNotifyMessage,
          value: policy?.blockedAppsNotify ?? false,
          onChanged: policy == null
              ? null
              : (value) => unawaited(
                  ref
                      .read(trafficPolicyControllerProvider.notifier)
                      .setBlockedAppsNotify(notify: value),
                ),
        ),
      ),
    );
  }
}

class _ProgramList extends ConsumerWidget {
  const _ProgramList({
    required this.header,
    required this.column,
    required this.end,
    required this.policy,
    required this.pauses,
  });

  final Widget header;
  final EdgeInsets column;
  final EdgeInsets end;
  final TrafficPolicy policy;
  final Map<String, DateTime> pauses;

  List<String> get paths => policy.blockedAppPaths;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(trafficPolicyControllerProvider.notifier);

    Future<void> remove(String path) => controller.editBlockedAppPaths(
      (paths) => [
        for (final entry in paths)
          if (entry != path) entry,
      ],
    );

    Widget row(String path) => AppDragRow<String>(
      data: path,
      entries: [
        _pauseItem(AppLocalizations.of(context), controller, path, pauses),
        const AppMenuDivider(),
        ...appRowMenu(
          context,
          ref,
          path,
          onDesktop: true,
          onRemove: () => unawaited(remove(path)),
        ),
      ],
      builder: (context, grip) =>
          _ProgramRow(path: path, pausedUntil: pauses[path], grip: grip),
    );
    return AppGroupedPrograms(
      header: header,
      column: column,
      end: end,
      policy: policy,
      paths: paths,
      emptyIcon: AppIcons.appBlock,
      row: row,
    );
  }
}

class _ProgramRow extends ConsumerWidget {
  const _ProgramRow({
    required this.path,
    required this.pausedUntil,
    required this.grip,
  });

  final String path;
  final DateTime? pausedUntil;
  final Widget? grip;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ProgramRow(
    path: path,
    name: ref.watch(
      installedNamesProvider.select((names) => names[programKey(path)]),
    ),
    details: [
      if (_pausedLabel(context, pausedUntil) case final label?)
        Text(
          label,
          style: context.typography.label.copyWith(
            color: context.colors.textMuted,
          ),
        ),
    ],
    grip: grip,
  );
}
