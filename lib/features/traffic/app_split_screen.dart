import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../app/setting_links.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../core/result.dart';
import '../../data/desktop/service_protocol.dart';
import '../../data/platform/host_capabilities.dart';
import '../../data/platform/platform_providers.dart';
import '../../data/platform/system_channel.dart';
import '../../data/share/share_providers.dart';
import '../../data/traffic/program_path.dart';
import '../../data/traffic/split_driver.dart';
import '../../data/traffic/split_driver_status.dart';
import '../../domain/traffic/key_bound_rules.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_drag.dart';
import '../../shared/widgets/app_pick.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_hold_button.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/private_text.dart';
import '../../shared/widgets/setting_anchor.dart';
import '../home/connection_providers.dart';
import '../home/live_reconfigure_providers.dart';
import '../home/reconnect_banner.dart';
import '../servers/servers_providers.dart';
import 'app_groups.dart';
import '../../shared/format/byte_rate.dart';
import 'app_monitor_providers.dart';
import 'app_list_actions.dart';
import 'app_picker.dart';
import 'bypass_suggestion_sheet.dart';
import 'key_bound_card.dart';
import 'program_picker.dart';
import 'program_row.dart';
import '../settings/privacy_providers.dart';
import 'apps_providers.dart';
import 'split_driver_providers.dart';
import 'traffic_providers.dart';
import '../../shared/widgets/app_modal.dart';
import '../settings/profile_section_gate.dart';
import '../settings/settings_profiles_providers.dart';
import '../../domain/settings/settings_profile.dart';

class AppSplitScreen extends ConsumerStatefulWidget {
  const AppSplitScreen({super.key});

  @override
  ConsumerState<AppSplitScreen> createState() => _AppSplitScreenState();
}

class _AppSplitScreenState extends ConsumerState<AppSplitScreen> {
  /// Non-null while apps are picked out for one action.
  Set<String>? _selected;

  /// The programs pointed at while picking out on the desktop, which lists
  /// only the chosen ones. They stay in view unpicked, and join no list.
  List<String> _pointedAt = const [];
  final AppPickAnchor<String> _anchor = AppPickAnchor();

  bool _removingDriver = false;

  bool _tickingAll = false;

  /// The menu item only unfolds the hold that removes the driver.
  bool _driverRemovalOpen = false;

  @override
  void initState() {
    super.initState();
    // Another VPN comes and goes on its own, so what it blocks is re-read on open.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ref.read(onDesktopHostProvider)) {
        ref.invalidate(splitDriverControllerProvider);
      }
    });
  }

  Future<void> _removeDriver() async {
    final l10n = AppLocalizations.of(context);
    setState(() => _removingDriver = true);
    await _driverBehindThePrompt(
      context,
      confirmLabel: l10n.commonDelete,
      act: ({required bool acceptExposure}) => ref
          .read(splitDriverControllerProvider.notifier)
          .uninstall(acceptExposure: acceptExposure),
    );
    if (!mounted) return;
    setState(() {
      _removingDriver = false;
      _driverRemovalOpen = false;
    });
  }

  void _endPicking() => setState(() {
    _selected = null;
    _pointedAt = const [];
  });

  void _pickProgram(String path) {
    final policy = ref.read(editedTrafficPolicyProvider) ?? TrafficPolicy.empty;
    String? known;
    for (final program in [...policy.appPaths, ..._pointedAt]) {
      if (programKey(program) == programKey(path)) known = program;
    }
    setState(() {
      _selected = {...?_selected, known ?? path};
      if (known == null) _pointedAt = [..._pointedAt, path];
    });
  }

  /// Those not listed stay picked out: a category takes only what a list holds.
  Future<void> _fileSelected(Set<String> apps, Set<String> unlisted) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final onDesktop = ref.read(onDesktopHostProvider);
    if (!await fileAppsUnderGroup(context, ref, apps, onDesktop: onDesktop) ||
        !mounted) {
      return;
    }
    unlisted.isEmpty
        ? _endPicking()
        : setState(() => _selected = {...unlisted});
    toasts.success(l10n.commonMoved(apps.length));
  }

  /// The apps stay picked out unless they were sent somewhere.
  Future<void> _sendInProfiles(Set<String> apps) async {
    final sent = await context.push<bool>(
      AppRoutes.appWay,
      extra: (apps: {...apps}),
    );
    if (mounted && (sent ?? false)) _endPicking();
  }

  Future<void> _toggle(String package, {required bool checked}) async {
    final leaves = checked == _excludes(ref) && _isBrowser(ref, package);
    final say = _browserLeft(ref, AppLocalizations.of(context), package);
    final controller = ref.read(trafficPolicyControllerProvider.notifier);
    final edited = await controller.editAppPackages(
      (packages) => withAppToggled(packages, package, checked: checked),
    );
    if (!leaves || edited is Failure) return;
    say(
      () => controller.editAppPackages(
        (packages) => withAppToggled(packages, package, checked: !checked),
      ),
    );
  }

  Future<void> _tickAll(List<String> packages) async {
    if (_tickingAll) return;
    _tickingAll = true;
    try {
      final ticked = _excludes(ref) ? await _pastTunnel(packages) : packages;
      if (ticked != null && mounted) await _tick(ticked);
    } finally {
      _tickingAll = false;
    }
  }

  /// Which of [packages] to send past the tunnel, null where the question was
  /// dismissed. Waits for the browsers: unknown, they would go silently.
  Future<List<String>?> _pastTunnel(List<String> packages) async {
    final browsers = await ref.read(browsersProvider.future);
    if (!mounted) return null;
    if (browsers != null && !packages.any(browsers.contains)) return packages;
    final answer = await _askTickAll(context, known: browsers != null);
    switch (answer) {
      case null:
        return null;
      case _TickAll.every:
        return packages;
      case _TickAll.butBrowsers:
        if (!mounted) return null;
        final left = await ref.read(browsersProvider.future) ?? browsers;
        return [
          for (final package in packages)
            if (!(left?.contains(package) ?? false)) package,
        ];
      case _TickAll.askAgain:
        if (!mounted) return null;
        ref.invalidate(browsersProvider);
        return _pastTunnel(packages);
    }
  }

  Future<void> _tick(List<String> ticked) async {
    await ref
        .read(trafficPolicyControllerProvider.notifier)
        .editAppPackages(
          (current) => [
            ...current,
            for (final package in ticked)
              if (!current.contains(package)) package,
          ],
        );
  }

  Future<void> _addProgram(String path) async {
    final leaves = _excludes(ref) && _isBrowser(ref, path);
    final say = _browserLeft(ref, AppLocalizations.of(context), path);
    final controller = ref.read(trafficPolicyControllerProvider.notifier);
    final added = await controller.editAppPaths((paths) => [...paths, path]);
    if (!leaves || added is Failure) return;
    say(
      () => controller.editAppPaths(
        (paths) => [
          for (final entry in paths)
            if (entry != path) entry,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Edits come one after another here: a notice about them is said once.
    ref.listen(sessionNoticesSaidProvider, (_, _) {});
    final l10n = AppLocalizations.of(context);
    final onDesktop = ref.watch(onDesktopHostProvider);
    if (!onDesktop) ref.watch(newAppsIntakeProvider);

    final policy =
        ref.watch(editedTrafficPolicyProvider) ?? TrafficPolicy.empty;

    final driver = onDesktop
        ? ref.watch(splitDriverControllerProvider).value
        : const SplitDriverStatus();
    final usable = !onDesktop || (driver?.ready ?? false);
    final opens = ref.watch(deviceTraitsControllerProvider).opensDocuments;
    final usage = ref.watch(appUsageProvider).value ?? AppUsage.none;
    final keyRules = onDesktop
        ? KeyBoundRules.empty
        : ref.watch(activeKeyBoundRulesProvider);
    ref.watch(browsersProvider);
    final hasProfiles =
        ref.watch(profilesEnabledControllerProvider) &&
        (ref.watch(settingsProfilesControllerProvider).value ??
                SettingsProfiles.empty)
            .profiles
            .isNotEmpty;
    final listed = onDesktop ? policy.appPaths : policy.appPackages;
    final unlisted = {...?_selected}.difference(listed.toSet());

    return AppScreen(
      title: l10n.screenAppSplit,
      wide: true,
      actions: [
        if (appTrafficSupported)
          AppScreenAction(
            icon: AppIcons.appMonitor,
            tooltip: l10n.appMonitorTitle,
            onPressed: () => unawaited(context.push(AppRoutes.appMonitor)),
          ),
        if (listed.isNotEmpty || hasProfiles || _selected != null)
          AppScreenAction(
            icon: AppIcons.check,
            tooltip: l10n.appGroupSelect,
            onPressed: () => _selected == null
                ? setState(() => _selected = {})
                : _endPicking(),
          ),
      ],
      menu: [
        if (!onDesktop) ...[
          AppMenuItem(
            label: l10n.appBypassSuggestTitle,
            icon: AppIcons.tip,
            onSelected: () => unawaited(showBypassSuggestionSheet(context)),
          ),
          const AppMenuDivider(),
        ],
        if (opens)
          AppMenuItem(
            label: l10n.appListImport,
            icon: AppIcons.file,
            enabled: usable,
            onSelected: () => unawaited(importAppList(context, ref)),
          ),
        AppMenuItem(
          label: l10n.appListExport,
          icon: AppIcons.exportConfig,
          onSelected: () => unawaited(exportAppList(context, ref)),
        ),
        AppMenuItem(
          label: l10n.commonShare,
          icon: AppIcons.share,
          onSelected: () => unawaited(exportAppList(context, ref, share: true)),
        ),
        if (onDesktop && appSplitHasDriver && _driverSettled(driver)) ...[
          const AppMenuDivider(),
          AppMenuItem(
            label: l10n.appSplitDriverRemove,
            icon: AppIcons.delete,
            danger: true,
            enabled: !_removingDriver,
            onSelected: () =>
                setState(() => _driverRemovalOpen = !_driverRemovalOpen),
          ),
        ],
      ],
      // On the phone the list is ticked itself, so only a category is made.
      create: _selected != null
          ? [
              if (onDesktop && hasProfiles)
                ...programAddItems(
                  context,
                  ref,
                  listed: const [],
                  add: (path) async {
                    if (mounted && _selected != null) _pickProgram(path);
                  },
                  enabled: usable,
                  folders: true,
                  follows: false,
                ),
            ]
          : [
              if (onDesktop) ...[
                ...programAddItems(
                  context,
                  ref,
                  listed: policy.appPaths,
                  add: _addProgram,
                  enabled: usable,
                  folders: true,
                ),
                const AppMenuDivider(),
              ],
              appGroupAddItem(context, ref),
            ],
      bottom: switch (_selected) {
        final selected? => AppGroupSelectionBar(
          count: selected.length,
          unlisted: unlisted.length,
          onSelectAll: listed.isEmpty
              ? null
              : () => setState(() => _selected = {...selected, ...listed}),
          onMove: selected.length == unlisted.length
              ? null
              : () => unawaited(
                  _fileSelected(selected.difference(unlisted), unlisted),
                ),
          onSeveral: hasProfiles
              ? () => unawaited(_sendInProfiles(selected))
              : null,
          onClose: _endPicking,
          onExtend: (step) => setState(
            () => _selected = _anchor.extend(_selected, step) ?? _selected,
          ),
        ),
        null => null,
      },
      edgeToEdge: (context, column, end) => ProfileSectionFrame(
        section: ProfileSection.apps,
        padding: column,
        fills: true,
        child: Builder(
          builder: (context) {
            final header = _Header(
              policy: policy,
              driver: driver,
              removal: onDesktop && appSplitHasDriver && _driverSettled(driver)
                  ? _DriverRemoval(
                      open: _driverRemovalOpen,
                      removing: _removingDriver,
                      onRemove: () => unawaited(_removeDriver()),
                    )
                  : null,
              keyRules: keyRules,
              usable: usable,
              onDesktop: onDesktop,
            );
            if (!onDesktop) {
              final grouped = policy.appsByGroup(policy.appPackages);
              return AppPicker(
                anchor: _anchor,
                padding: column + end,
                namesSharedUid: true,
                selected: policy.appPackages,
                onToggled: (package, {required checked}) =>
                    unawaited(_toggle(package, checked: checked)),
                onTickAll: (packages) => unawaited(_tickAll(packages)),
                header: header,
                rowMenu: (package) =>
                    appRowMenu(context, ref, package, onDesktop: false),
                usageOf: (package) => _usageLabel(usage, package, context),
                // Ticking it here takes it off that list.
                noteOf: (package) => policy.blockedAppPackages.contains(package)
                    ? l10n.screenAppBlock
                    : null,
                selection: _selected,
                onSelection: (picked) => setState(() => _selected = picked),
                picksAny: hasProfiles,
                sections: [
                  for (final group in policy.appGroups)
                    if (grouped[group.id] ?? const <String>{}
                        case final members)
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
                  move: (controller) => controller.fileApps(
                    packages.toSet(),
                    null,
                    onDesktop: false,
                  ),
                ),
                onPlace: (packages, beside, {required after}) => dropApps(
                  context,
                  ref,
                  packages,
                  into: policy.appGroupById(policy.appGroupOf[beside]),
                  onDesktop: false,
                  move: (controller) => controller.placeApps(
                    packages,
                    beside,
                    after: after,
                    onDesktop: false,
                  ),
                ),
              );
            }
            return _ProgramList(
              header: header,
              column: column,
              end: end,
              policy: policy,
              enabled: usable,
              tracked: driver?.tracked ?? const <String>[],
              rejected: driver?.rejected ?? const <String>[],
              folders: driver?.folders ?? const <SplitFolder>[],
              programLimit: driver?.programLimit,
              acting: (driver?.active ?? false) && policy.appsEnabled,
              selection: _selected,
              onSelection: (picked) => setState(() => _selected = picked),
              anchor: _anchor,
              pointedAt: [
                for (final path in _pointedAt)
                  if (!listed.contains(path)) path,
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Whether the list names what leaves the tunnel, as the mode switch reads
/// [AppsMode.all] too.
bool _excludes(WidgetRef ref) =>
    (ref.read(editedTrafficPolicyProvider) ?? TrafficPolicy.empty).appsMode !=
    AppsMode.onlyListed;

bool _isBrowser(WidgetRef ref, String app) =>
    ref.read(browsersProvider).value?.contains(app) ?? false;

/// A browser past the tunnel shows sites the real address, so the change is
/// said once it is made, with the way back. Read before the write is awaited.
void Function(Future<Result<void>> Function() undo) _browserLeft(
  WidgetRef ref,
  AppLocalizations l10n,
  String app,
) {
  final toasts = ref.read(toastQueueProvider.notifier);
  final name = appNameOf(ref, app);
  return (undo) => toasts.undoable(
    l10n.appSplitBrowserTitle,
    description: l10n.appSplitBrowserMessage(name),
    undoLabel: l10n.commonUndo,
    onUndo: () => unawaited(undo()),
  );
}

enum _TickAll { every, butBrowsers, askAgain }

/// Null where the dialog was dismissed. With the browsers not [known] they
/// cannot be left out, only asked about again.
Future<_TickAll?> _askTickAll(BuildContext context, {required bool known}) {
  final l10n = AppLocalizations.of(context);
  return showAppDialog<_TickAll>(
    context: context,
    builder: (context) => AppDialog(
      icon: AppIcons.appSplit,
      title: known
          ? l10n.appSplitTickAllBrowsersTitle
          : l10n.appSplitTickAllBrowsersUnknown,
      message: l10n.appSplitTickAllBrowsersMessage,
      answers: [
        AppAnswer.dismiss(
          label: MaterialLocalizations.of(context).cancelButtonLabel,
          onPressed: () => Navigator.of(context).pop(),
        ),
        AppAnswer.alternative(
          label: l10n.appSplitTickAllEvery,
          onPressed: () => Navigator.of(context).pop(_TickAll.every),
        ),
        AppAnswer(
          label: known ? l10n.appSplitTickAllButBrowsers : l10n.commonRetry,
          onPressed: () =>
              Navigator.of(context)
                  .pop(known ? _TickAll.butBrowsers : _TickAll.askAgain),
        ),
      ],
    ),
  );
}

/// The chosen packages the device does not have now. An update takes its
/// package away for a moment, so they are said, never dropped by themselves.
List<String> _missingPackages(
  List<String> chosen,
  List<InstalledApp>? installed,
) {
  if (installed == null) return const [];
  final present = {for (final app in installed) app.packageName};
  return [
    for (final package in chosen)
      if (!present.contains(package)) package,
  ];
}

Future<void> _dropMissing(
  WidgetRef ref,
  AppLocalizations l10n,
  List<String> missing,
) async {
  final toasts = ref.read(toastQueueProvider.notifier);
  await ref
      .read(trafficPolicyControllerProvider.notifier)
      .editAppPackages(
        (packages) => [
          for (final package in packages)
            if (!missing.contains(package)) package,
        ],
      );
  toasts.info(l10n.appSplitRemovedApps(missing.length));
}

class _Header extends ConsumerWidget {
  const _Header({
    required this.policy,
    required this.driver,
    required this.removal,
    required this.keyRules,
    required this.usable,
    required this.onDesktop,
  });

  final TrafficPolicy policy;
  final SplitDriverStatus? driver;
  final _DriverRemoval? removal;
  final KeyBoundRules keyRules;
  final bool usable;
  final bool onDesktop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final controller = ref.read(trafficPolicyControllerProvider.notifier);
    final unreached = driver?.unreached ?? const <String>[];
    final missing = onDesktop
        ? const <String>[]
        : _missingPackages(
            policy.appPackages,
            ref.watch(installedAppsProvider).value,
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (onDesktop && !_driverSettled(driver)) ...[
          _DriverSection(status: driver),
          SizedBox(height: context.spacing.md),
        ],
        if (driver case final status? when onDesktop && status.returnable) ...[
          _OriginalStopped(inUse: status.active),
          SizedBox(height: context.spacing.md),
        ],
        ?removal,
        if (onDesktop &&
            policy.appsEnabled &&
            policy.appPaths.isNotEmpty &&
            unreached.isNotEmpty) ...[
          AppBanner(
            kind: AppMessageKind.warning,
            title: l10n.appSplitUnreachedTitle,
            message: l10n.appSplitUnreachedMessage(unreached.join(', ')),
          ),
          SizedBox(height: context.spacing.md),
        ],
        if (onDesktop &&
            policy.appsEnabled &&
            policy.appPaths.isNotEmpty &&
            (driver?.partial ?? false)) ...[
          const _PartialCoverage(),
          SizedBox(height: context.spacing.md),
        ],
        if (ref.watch(appsBehindControllerProvider)) ...[
          ReconnectBanner(message: l10n.appSplitAppsBehind),
          SizedBox(height: context.spacing.md),
        ],
        if (missing.isNotEmpty) ...[
          AppBanner(
            kind: AppMessageKind.warning,
            message: l10n.appSplitMissingApps(missing.length),
            action: AppButton(
              label: l10n.appSplitMissingRemove,
              variant: AppButtonVariant.tonal,
              onPressed: () => unawaited(_dropMissing(ref, l10n, missing)),
            ),
          ),
          SizedBox(height: context.spacing.md),
        ],
        if (keyRules.apps.isNotEmpty) ...[
          KeyBoundAppsCard(rules: keyRules, policy: policy),
          SizedBox(height: context.spacing.md),
        ],
        // Shown for an empty list only, later it is in the menu.
        if (!onDesktop && policy.appPackages.isEmpty) ...[
          AppCard(
            padding: EdgeInsets.zero,
            child: AppNavigationTile(
              icon: AppIcons.tip,
              title: l10n.appBypassSuggestTitle,
              subtitle: l10n.appBypassSuggestTeaser,
              onTap: () => unawaited(showBypassSuggestionSheet(context)),
            ),
          ),
          SizedBox(height: context.spacing.md),
        ],
        SettingAnchor(
          link: SettingLink.splitTunnelingAppsEnabled,
          child: AppCard(
            padding: EdgeInsets.zero,
            child: AppSwitchTile(
              icon: AppIcons.appSplit,
              title: l10n.appSplitEnabled,
              value: policy.appsEnabled,
              onChanged: usable
                  ? (value) => controller.setAppsEnabled(enabled: value)
                  : null,
            ),
          ),
        ),
        SizedBox(height: context.spacing.md),
        AppCard(
          padding: EdgeInsets.zero,
          child: AppChoiceTiles<AppsMode>(
            choices: [
              AppChoice(
                value: AppsMode.onlyListed,
                icon: AppIcons.security,
                title: l10n.appSplitOnlyListed,
              ),
              AppChoice(
                value: AppsMode.allExceptListed,
                icon: AppIcons.transport,
                title: l10n.appSplitAllExcept,
              ),
            ],
            value: policy.appsMode == AppsMode.onlyListed
                ? AppsMode.onlyListed
                : AppsMode.allExceptListed,
            onChanged: controller.setAppsMode,
          ),
        ),
        if (onDesktop && policy.appsMode == AppsMode.onlyListed) ...[
          SizedBox(height: context.spacing.sm),
          AppHint(title: l10n.appSplitIncludeDns),
        ],
        // The desktop driver refuses an excluded program, a listed one needs this.
        if (policy.appsEnabled &&
            (!onDesktop || policy.appsMode == AppsMode.onlyListed)) ...[
          SizedBox(height: context.spacing.md),
          SettingAnchor(
            link: SettingLink.splitTunnelingAppsStrict,
            child: AppCard(
              padding: EdgeInsets.zero,
              child: AppSwitchTile(
                icon: AppIcons.strictSplit,
                title: l10n.appSplitStrict,
                subtitle: l10n.appSplitStrictMessage,
                value: policy.strictSplitTunnel,
                onChanged: (value) =>
                    unawaited(controller.setStrictSplitTunnel(enabled: value)),
              ),
            ),
          ),
          if (!onDesktop && policy.strictSplitTunnel) const _StrictUncovered(),
        ],
      ],
    );
  }
}

class _StrictUncovered extends ConsumerWidget {
  const _StrictUncovered();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final protocol = ref.watch(activeProtocolProvider);
    // A session without a server has no address an excluded app could read.
    if (protocol == null ||
        !protocol.carriesTraffic ||
        protocol.gatesStrictSplit) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: EdgeInsets.all(context.spacing.xs),
      child: AppStatusLine(
        text: AppLocalizations.of(context).appSplitStrictUncovered,
        tone: AppStatusTone.warning,
      ),
    );
  }
}

/// Where the install stands while the driver is missing: the hold that removes
/// it, unfolded from the screen menu.
class _DriverRemoval extends StatelessWidget {
  const _DriverRemoval({
    required this.open,
    required this.removing,
    required this.onRemove,
  });

  final bool open;
  final bool removing;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    return AppReveal(
      child: open
          ? Padding(
              padding: EdgeInsets.only(bottom: spacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppHoldButton(
                    label: l10n.appSplitDriverRemove,
                    icon: AppIcons.delete,
                    confirmTitle: l10n.appSplitDriverRemoveConfirmTitle,
                    confirmMessage: l10n.appSplitDriverRemoveConfirmMessage,
                    loading: removing,
                    onConfirmed: removing ? null : onRemove,
                  ),
                  SizedBox(height: spacing.xs),
                  AppHint(title: l10n.appSplitDriverRemoveConfirmMessage),
                  AppHint(title: l10n.appSplitDriverRemoveHint),
                ],
              ),
            )
          : null,
    );
  }
}

/// Installed and usable: removal is then a menu item, not a section.
bool _driverSettled(SplitDriverStatus? status) =>
    status != null && status.usable && status.installed;

/// Asks the service on its own while shown, so the screen rebuilds only once
/// the watcher it retries is back.
class _PartialCoverage extends ConsumerStatefulWidget {
  const _PartialCoverage();

  @override
  ConsumerState<_PartialCoverage> createState() => _PartialCoverageState();
}

class _PartialCoverageState extends ConsumerState<_PartialCoverage> {
  static const Duration _recheck = Duration(seconds: 3);

  Timer? _timer;
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(_recheck, (_) => unawaited(_ask()));
  }

  Future<void> _ask() async {
    if (_asking) return;
    _asking = true;
    final status = await ref.read(splitDriverProvider).status();
    _asking = false;
    if (!mounted || !status.answered || status.partial) return;
    ref.invalidate(splitDriverControllerProvider);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AppBanner(
      kind: AppMessageKind.warning,
      title: l10n.appSplitPartialTitle,
      message: l10n.appSplitPartialMessage,
    );
  }
}

class _DriverSection extends ConsumerStatefulWidget {
  const _DriverSection({required this.status});

  final SplitDriverStatus? status;

  @override
  ConsumerState<_DriverSection> createState() => _DriverSectionState();
}

class _DriverSectionState extends ConsumerState<_DriverSection> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final status = widget.status;

    if (status == null) {
      return AppProgress(label: l10n.appSplitDriverChecking);
    }
    if (!status.usable) {
      return AppBanner(
        kind: AppMessageKind.warning,
        title: l10n.appSplitUnavailableTitle,
        message: _reasonText(l10n, status.reason),
        action: status.takeable
            ? AppButton(
                label: _busy
                    ? l10n.appSplitDriverTaking
                    : l10n.appSplitDriverTake,
                loading: _busy,
                onPressed: _busy ? null : () => _take(status.reason),
              )
            : null,
      );
    }
    if (!status.installed) {
      return AppBanner(
        kind: AppMessageKind.info,
        title: l10n.appSplitDriverTitle,
        message: l10n.appSplitDriverMissing,
        action: AppButton(
          label: _busy
              ? l10n.appSplitDriverInstalling
              : l10n.appSplitDriverInstall,
          loading: _busy,
          onPressed: _busy ? null : _install,
        ),
      );
    }
    return const SizedBox.shrink();
  }

  String _reasonText(AppLocalizations l10n, SplitDriverReason reason) =>
      switch (reason) {
        SplitDriverReason.mullvad => l10n.appSplitDriverBusyMullvad,
        SplitDriverReason.original => l10n.appSplitDriverBusyOriginal,
        SplitDriverReason.originalDriver =>
          l10n.appSplitDriverBusyOriginalDriver,
        SplitDriverReason.noAccess => l10n.appSplitDriverNoAccess,
        SplitDriverReason.foreign => l10n.appSplitDriverBusyForeign,
        SplitDriverReason.unloading => l10n.appSplitDriverUnloading,
        SplitDriverReason.unsupportedKernel => l10n.appSplitUnsupportedKernel,
        SplitDriverReason.unsupported ||
        SplitDriverReason.none => l10n.appSplitUnavailableMessage,
      };

  Future<void> _take(SplitDriverReason reason) async {
    final l10n = AppLocalizations.of(context);
    final manual = await showAppDialog<bool>(
      context: context,
      builder: (_) =>
          _TakeDialog(running: reason == SplitDriverReason.original),
    );
    if (manual == null || !mounted) return;

    setState(() => _busy = true);
    final result = await _driverBehindThePrompt(
      context,
      confirmLabel: l10n.appSplitDriverTake,
      act: ({required bool acceptExposure}) => ref
          .read(splitDriverControllerProvider.notifier)
          .take(manual: manual, acceptExposure: acceptExposure),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    _sayUnlessDeclined(ref, result, l10n.appSplitDriverTakeFailed);
  }

  Future<void> _install() async {
    final l10n = AppLocalizations.of(context);
    final agreed = await showAppConfirm(
      context: context,
      title: l10n.appSplitDriverConsentTitle,
      message: l10n.appSplitDriverConsentMessage,
      icon: AppIcons.install,
      confirmLabel: l10n.appSplitDriverInstall,
    );
    if (!agreed || !mounted) return;

    setState(() => _busy = true);
    final result = await _driverBehindThePrompt(
      context,
      confirmLabel: l10n.appSplitDriverInstall,
      act: ({required bool acceptExposure}) => ref
          .read(splitDriverControllerProvider.notifier)
          .install(acceptExposure: acceptExposure),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    _sayUnlessDeclined(ref, result, l10n.appSplitDriverFailed);
  }
}

/// A prompt the person turned down needs no word.
void _sayUnlessDeclined(WidgetRef ref, Result<void> result, String failed) {
  switch (result) {
    case Success():
    case Failure(
      failure: TunnelFailure(
        reason: TunnelFailureReason.splitDriverDeclined ||
            TunnelFailureReason.splitDriverExposed,
      ),
    ):
      break;
    case Failure():
      ref.read(toastQueueProvider.notifier).error(failed);
  }
}

/// Pops whether the original is kept from starting with Windows, null when dismissed.
class _TakeDialog extends StatefulWidget {
  const _TakeDialog({required this.running});

  /// False where the original's service is stopped and only its driver is left.
  final bool running;

  @override
  State<_TakeDialog> createState() => _TakeDialogState();
}

class _TakeDialogState extends State<_TakeDialog> {
  bool _manual = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AppDialog(
      title: l10n.appSplitDriverTakeTitle,
      message: widget.running
          ? l10n.appSplitDriverTakeMessage
          : l10n.appSplitDriverTakeLeftover,
      icon: AppIcons.warning,
      content: widget.running
          ? AppSwitchTile(
              title: l10n.appSplitDriverTakeManual,
              subtitle: _manual
                  ? l10n.appSplitDriverTakeManualOn
                  : l10n.appSplitDriverTakeManualOff,
              value: _manual,
              flush: true,
              onChanged: (value) => setState(() => _manual = value),
            )
          : null,
      answers: [
        AppAnswer.dismiss(
          label: MaterialLocalizations.of(context).cancelButtonLabel,
          onPressed: () => Navigator.of(context).pop(),
        ),
        AppAnswer(
          label: l10n.appSplitDriverTake,
          onPressed: () => Navigator.of(context).pop(_manual),
        ),
      ],
    );
  }
}

/// The way back for a client stopped from this screen.
class _OriginalStopped extends ConsumerStatefulWidget {
  const _OriginalStopped({required this.inUse});

  /// A policy of ours is in the driver, which the service does not pull out.
  final bool inUse;

  @override
  ConsumerState<_OriginalStopped> createState() => _OriginalStoppedState();
}

class _OriginalStoppedState extends ConsumerState<_OriginalStopped> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AppBanner(
      kind: AppMessageKind.info,
      title: l10n.appSplitDriverReturnTitle,
      message: widget.inUse
          ? l10n.appSplitDriverReturnBusy
          : l10n.appSplitDriverReturnMessage,
      action: AppButton(
        label: l10n.appSplitDriverReturn,
        loading: _busy,
        onPressed: _busy || widget.inUse ? null : _return,
      ),
    );
  }

  Future<void> _return() async {
    final l10n = AppLocalizations.of(context);
    setState(() => _busy = true);
    final result = await _driverBehindThePrompt(
      context,
      confirmLabel: l10n.appSplitDriverReturn,
      act: ({required bool acceptExposure}) => ref
          .read(splitDriverControllerProvider.notifier)
          .giveBack(acceptExposure: acceptExposure),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    _sayUnlessDeclined(ref, result, l10n.appSplitDriverReturnFailed);
  }
}

/// The helper sits where this account may write, so the prompt would raise
/// whatever file is there. The person's answer travels into the same call.
Future<Result<void>> _driverBehindThePrompt(
  BuildContext context, {
  required String confirmLabel,
  required Future<Result<void>> Function({required bool acceptExposure}) act,
}) async {
  final result = await act(acceptExposure: false);
  if (!context.mounted || !_exposed(result)) return result;
  final l10n = AppLocalizations.of(context);
  final anyway = await showAppConfirm(
    context: context,
    title: l10n.serviceInstallExposedTitle,
    message: l10n.serviceInstallExposedMessage,
    icon: AppIcons.security,
    confirmLabel: confirmLabel,
    danger: true,
  );
  if (!anyway || !context.mounted) return result;
  return act(acceptExposure: true);
}

bool _exposed(Result<void> result) => switch (result) {
  Failure(
    failure: TunnelFailure(reason: TunnelFailureReason.splitDriverExposed),
  ) =>
    true,
  _ => false,
};

/// «Today» where the count starts at midnight, as Android's does. The
/// service counts from the moment it was first asked.
String? _usageLabel(AppUsage usage, String app, BuildContext context) {
  final bytes = usage.of(app);
  if (bytes == null || bytes == 0) return null;
  final l10n = AppLocalizations.of(context);
  final amount = formatByteAmount(bytes, l10n);
  final since = usage.since;
  final now = DateTime.now();
  if (since == DateTime(now.year, now.month, now.day)) {
    return l10n.appUsageToday(amount);
  }
  final time = MaterialLocalizations.of(context)
      .formatTimeOfDay(TimeOfDay.fromDateTime(since));
  return l10n.appUsageSince(time, amount);
}

class _ProgramList extends ConsumerWidget {
  const _ProgramList({
    required this.header,
    required this.column,
    required this.end,
    required this.policy,
    required this.enabled,
    required this.tracked,
    required this.rejected,
    required this.folders,
    required this.programLimit,
    required this.acting,
    required this.selection,
    required this.onSelection,
    required this.anchor,
    required this.pointedAt,
  });

  /// Offered for picking out beside the list, which does not hold them.
  final List<String> pointedAt;

  final Widget header;
  final Set<String>? selection;
  final ValueChanged<Set<String>> onSelection;
  final AppPickAnchor<String> anchor;

  final EdgeInsets column;
  final EdgeInsets end;
  final TrafficPolicy policy;
  final bool enabled;

  final List<String> tracked;

  /// Said with or without a policy: when every chosen path fails, none goes in.
  final List<String> rejected;

  final List<SplitFolder> folders;
  final int? programLimit;

  /// Without a policy in the driver, «not running» would be said of every row.
  final bool acting;

  List<String> get paths => policy.appPaths;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final names = ref.watch(installedNamesProvider);
    final usage = ref.watch(appUsageProvider).value ?? AppUsage.none;
    final controller = ref.read(trafficPolicyControllerProvider.notifier);
    Widget beside(String path, Widget child) => AppDropSlot<String>(
      accepts: (dragged) => dragged != path,
      onDrop: (dragged, {required after}) => dropApps(
        context,
        ref,
        dragged,
        into: policy.appGroupById(policy.appGroupOf[path]),
        onDesktop: true,
        move: (controller) =>
            controller.placeApps(dragged, path, after: after, onDesktop: true),
      ),
      child: child,
    );

    Widget row(String path) {
      final name = names[programKey(path)];
      final picked = selection;
      final listed = !pointedAt.contains(path);
      return AppDragRow<String>(
        data: path,
        // Let go in a category, a program of no list would join this one.
        draggable: enabled && listed,
        carries: () => picked != null && picked.contains(path)
            ? [
                for (final other in picked)
                  if (!pointedAt.contains(other)) other,
              ]
            : [path],
        entries: selection == null
            ? appRowMenu(
                context,
                ref,
                path,
                onDesktop: true,
                onReplace: enabled
                    ? () => unawaited(_replace(context, ref, path))
                    : null,
                onRemove: enabled
                    ? () => unawaited(_remove(context, ref, path))
                    : null,
              )
            : const <AppMenuEntry>[],
        onTap: selection == null ? null : () => _pick(path, appPickGesture()),
        builder: (context, grip) {
          final row = _ProgramRow(
            grip: grip,
            listed: listed,
            picked: selection?.contains(path),
            onPick: () => _pick(path, appPickGesture()),
            path: path,
            name: name,
            usage: _usageLabel(usage, path, context),
            folder: folders.where((folder) => folder.path == path).firstOrNull,
            programLimit: programLimit,
            mode: policy.appsMode,
            state: !listed
                ? null
                : rejected.contains(path)
                ? _ProgramState.rejected
                : !acting
                ? null
                : tracked.contains(path)
                ? _ProgramState.acting
                : _ProgramState.idle,
            onReplace: enabled
                ? () => unawaited(_replace(context, ref, path))
                : null,
            onUseFound: enabled
                ? (found) => unawaited(controller.replaceAppPath(path, found))
                : null,
          );
          return selection == null && enabled
              ? AppModifierClicks(
                  onClick: (gesture) => _pick(path, gesture),
                  child: row,
                )
              : row;
        },
      );
    }

    return AppGroupedPrograms(
      header: header,
      column: column,
      end: end,
      policy: policy,
      paths: paths,
      emptyIcon: AppIcons.application,
      emptyGroups: true,
      extra: pointedAt,
      row: (path) =>
          pointedAt.contains(path) ? row(path) : beside(path, row(path)),
    );
  }

  /// A Shift range runs through the programs of the same category.
  void _pick(String path, AppPickGesture gesture) {
    final group = pointedAt.contains(path) ? null : policy.appGroupOf[path];
    final order = [
      if (group == null) ...pointedAt,
      for (final other in paths)
        if (policy.appGroupOf[other] == group) other,
    ];
    onSelection(anchor.pick(selection, path, gesture, order));
  }

  /// No guess by name: the file the person points at is the one sent to the
  /// driver and the kill switch. A folder is replaced by a folder.
  Future<void> _replace(
    BuildContext context,
    WidgetRef ref,
    String path,
  ) async {
    final files = ref.read(fileExchangeProvider);
    final picked = isProgramFolder(path)
        ? switch (await files.pickFolderPath()) {
            final String folder => programFolderEntry(folder),
            null => null,
          }
        : await files.pickFilePath(extensions: const ['exe']);
    if (picked == null || picked == path || !context.mounted) return;
    await ref
        .read(trafficPolicyControllerProvider.notifier)
        .replaceAppPath(path, picked);
  }

  Future<void> _remove(BuildContext context, WidgetRef ref, String path) async {
    final controller = ref.read(trafficPolicyControllerProvider.notifier);
    final leaves = !_excludes(ref) && _isBrowser(ref, path);
    final say = _browserLeft(ref, AppLocalizations.of(context), path);
    final place = paths.indexOf(path);
    final removed = await controller.editAppPaths(
      (paths) => [
        for (final entry in paths)
          if (entry != path) entry,
      ],
    );
    if (!leaves || removed is Failure) return;
    say(
      () => controller.editAppPaths(
        (paths) => paths.contains(path) ? paths : [...paths]
          ..insert(math.min(math.max(place, 0), paths.length), path),
      ),
    );
  }
}

enum _ProgramState { acting, idle, rejected }

class _ProgramRow extends StatelessWidget {
  const _ProgramRow({
    required this.path,
    required this.name,
    required this.mode,
    required this.state,
    required this.grip,
    required this.onReplace,
    required this.onUseFound,
    required this.listed,
    required this.picked,
    required this.onPick,
    required this.usage,
    required this.folder,
    required this.programLimit,
  });

  final String path;

  final String? usage;

  /// What the service found in a chosen folder. Null for a program, and for a
  /// folder no policy in force names.
  final SplitFolder? folder;
  final int? programLimit;

  final bool listed;

  /// Null outside picking out, where the row offers removal instead.
  final bool? picked;
  final VoidCallback onPick;

  final AppsMode mode;

  /// Null where the system does not know it, often for a file-dialog path.
  final String? name;

  /// Null while nothing is in the driver, which is not the same as «idle».
  final _ProgramState? state;

  final Widget? grip;

  /// Offered where the driver could not name the file.
  final VoidCallback? onReplace;

  final ValueChanged<String>? onUseFound;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final l10n = AppLocalizations.of(context);
    final isFolder = isProgramFolder(path);

    return ProgramRow(
      path: path,
      name: name,
      grip: grip,
      details: [
        if (!listed)
          Text(
            l10n.appSplitUnlisted,
            style: context.typography.label.copyWith(color: colors.textMuted),
          ),
        if (usage case final usage?)
          Text(
            usage,
            maxLines: 1,
            style: context.typography.label.copyWith(color: colors.textMuted),
          ),
        if (folder case final folder?) ...[
          Text(
            folder.programs == 0
                ? l10n.appSplitFolderEmpty
                : l10n.appSplitFolderPrograms(folder.programs),
            style: context.typography.label.copyWith(
              color: folder.programs == 0 ? colors.warning : colors.textMuted,
            ),
          ),
          if (folder.truncated && programLimit != null)
            Text(
              l10n.appSplitFolderTruncated(programLimit!),
              style: context.typography.label.copyWith(color: colors.warning),
            ),
        ],
        if (state != null) ...[
          SizedBox(height: spacing.xs),
          Text(
            switch ((state, mode)) {
              (_ProgramState.idle, _) => AppLocalizations.of(
                context,
              ).appSplitProgramIdle,
              (_ProgramState.rejected, _) when isFolder =>
                l10n.appSplitFolderRejected,
              (_ProgramState.rejected, _) => l10n.appSplitProgramRejected,
              (_, AppsMode.onlyListed) => AppLocalizations.of(
                context,
              ).appSplitProgramInTunnel,
              _ => AppLocalizations.of(context).appSplitProgramActing,
            },
            style: context.typography.label.copyWith(
              color: switch (state) {
                _ProgramState.acting => colors.success,
                _ProgramState.rejected => colors.warning,
                _ => colors.textMuted,
              },
            ),
          ),
          if (state == _ProgramState.rejected && picked == null) ...[
            if (!isFolder) _FoundReplacement(path: path, onUse: onUseFound),
            AppButton(
              label: l10n.appSplitProgramReplace,
              variant: AppButtonVariant.text,
              icon: isFolder ? AppIcons.programFolder : AppIcons.file,
              onPressed: onReplace,
            ),
          ],
        ],
      ],
      trailing: switch (picked) {
        final picked? => AppCheckbox(
          value: picked,
          onChanged: (_) => onPick(),
          label: null,
        ),
        null => null,
      },
    );
  }
}

/// The likely new place of a program an update moved, shown in full: only the
/// person decides it is the same program.
class _FoundReplacement extends ConsumerWidget {
  const _FoundReplacement({required this.path, required this.onUse});

  final String path;
  final ValueChanged<String>? onUse;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final found = ref.watch(programReplacementProvider(path)).value;
    if (found == null) return const SizedBox.shrink();
    final onUse = this.onUse;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(height: context.spacing.xs),
        PrivateText(
          found,
          category: PrivacyCategory.rules,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: context.typography.label.copyWith(
            color: context.colors.textSecondary,
          ),
        ),
        AppButton(
          label: AppLocalizations.of(context).appSplitProgramUseFound,
          variant: AppButtonVariant.text,
          icon: AppIcons.check,
          onPressed: onUse == null ? null : () => onUse(found),
        ),
      ],
    );
  }
}
