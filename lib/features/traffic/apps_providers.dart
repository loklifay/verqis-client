import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/theme/theme_providers.dart';
import '../../core/errors.dart';
import '../../core/result.dart';
import '../../core/logging/app_logger.dart';
import '../../data/config/json_read.dart';
import '../../data/platform/platform_providers.dart';
import '../../data/platform/system_channel.dart';
import '../../data/tunnel/tunnel_channel_provider.dart';
import '../../data/traffic/browser_catalog.dart';
import '../../data/traffic/program_path.dart';
import '../../data/traffic/program_replacement.dart';
import '../../domain/traffic/bypass_suggestion.dart';
import '../../domain/traffic/traffic_policy.dart';
import 'split_driver_providers.dart';
import 'traffic_providers.dart';
import '../../data/settings/preference_writes.dart';

part 'apps_providers.g.dart';

const AppLogger _logger = AppLogger('apps');

const String _appsShowSystemKey = 'apps.showSystem';
const String _appsViewKey = 'apps.view';

const Set<String> appsPreferenceKeys = <String>{
  _appsShowSystemKey,
  _appsViewKey,
};

enum AppsShown { all, chosen, rest }

enum AppsOrder { name, chosenFirst }

enum AppsView { list, grid }

/// Kept for the life of the app: asking costs a walk over hundreds of
/// shortcuts or a round trip to the package manager. Asked again after any
/// package changes.
@Riverpod(keepAlive: true)
Future<List<InstalledApp>> installedApps(Ref ref) {
  ref.listen(packageChangesProvider, (_, _) => ref.invalidateSelf());
  return ref.watch(systemChannelProvider).installedApps();
}

/// Watched by the screens that list apps: what the engine already blocks as
/// installed after the switch went on is blocked and marked in the list too.
@riverpod
void newAppsIntake(Ref ref) {
  Future<void> take(List<InstalledApp> apps) async {
    final taken = await ref
        .read(trafficPolicyControllerProvider.notifier)
        .takeNewApps(apps);
    if (taken case Failure(:final failure)) {
      _logger.failure('New apps were not blocked', failure);
    }
  }

  ref.listen(installedAppsProvider, (_, next) {
    if (next.value case final apps?) unawaited(take(apps));
  }, fireImmediately: true);
}

/// Takes the pauses the Android service gave from its notification into the
/// settings, and then tells the service it need not keep them: from there on
/// the config carries them, and a block given back here holds.
@Riverpod(keepAlive: true)
class AppsLetThroughIntake extends _$AppsLetThroughIntake {
  /// Pauses already handled, so the statuses repeating them start nothing.
  /// One for an app not blocked here stays with the service until it ends.
  final Set<(String, DateTime)> _handled = {};

  @override
  void build() {}

  void report(Map<String, DateTime> given) {
    final fresh = {
      for (final MapEntry(:key, :value) in given.entries)
        if (_handled.add((key, value))) key: value,
    };
    if (fresh.isNotEmpty) unawaited(_take(fresh));
  }

  Future<void> _take(Map<String, DateTime> given) async {
    final policies = ref.read(trafficPolicyControllerProvider.notifier);
    if (await policies.takeAppsLetThrough(given) case Failure(:final failure)) {
      _logger.failure('The pauses of the notification were not kept', failure);
      _handled.removeAll([
        for (final MapEntry(:key, :value) in given.entries) (key, value),
      ]);
      return;
    }
    final pauses =
        ref.read(trafficPolicyControllerProvider).value?.blockedAppPauses ??
        const <String, DateTime>{};
    final taken = {
      for (final MapEntry(:key, :value) in given.entries)
        if (pauses[key] case final held? when !held.isBefore(value)) key: value,
    };
    if (taken.isEmpty) return;
    try {
      await ref.read(tunnelChannelProvider).forgetAppsLetThrough(taken);
    } on AppFailure catch (failure) {
      _logger.failure('The service was not told the pauses were kept', failure);
      _handled.removeAll([
        for (final MapEntry(:key, :value) in taken.entries) (key, value),
      ]);
    }
  }
}

/// Without equality: the provider drops a value equal to the one before, and
/// a package installed and then removed names itself twice in a row.
final class PackageChange {
  PackageChange(this.packageName);

  final String packageName;
}

/// Started by the first cached list or icon and kept: the system tells only
/// those listening at the time.
@Riverpod(keepAlive: true)
Stream<PackageChange> packageChanges(Ref ref) =>
    ref.watch(systemChannelProvider).packageChanges().map(PackageChange.new);

/// [apps] leave the tunnel together: beside [app], the chosen packages of its
/// uid, which keep it inside while they stay on an «only these» list.
typedef BypassCandidate = ({
  InstalledApp app,
  Set<BypassSignal> signals,
  Set<String> apps,
});

/// The store costs a call to the system per package, so it is asked only of
/// what the tunnel carries, anew whenever the suggestions open.
@riverpod
Future<List<BypassCandidate>> bypassCandidates(Ref ref) async {
  final channel = ref.watch(systemChannelProvider);
  final policy = ref.watch(editedTrafficPolicyProvider) ?? TrafficPolicy.empty;
  final installed = await ref.watch(installedAppsProvider.future);
  final routing = policy.appRouting(onDesktop: false);
  final groups = sharedUidGroups(installed);
  Iterable<String> sharing(InstalledApp app) => [
    for (final member in groups[app.packageName] ?? [app]) member.packageName,
  ];
  final carried = [
    for (final app in installed)
      if (routing.sendsGroupThroughTunnel(sharing(app))) app,
  ];
  if (carried.isEmpty) return const [];
  final installers = await channel.installersOf([
    for (final app in carried) app.packageName,
  ]);
  return [
    for (final app in carried)
      if (bypassSignalsOf(
            app.packageName,
            installer: installers[app.packageName],
          )
          case final signals when signals.isNotEmpty)
        (
          app: app,
          signals: signals,
          apps: {app.packageName, ...sharing(app).where(routing.isChosen)},
        ),
  ];
}

@Riverpod(keepAlive: true)
BrowserCatalog browserCatalog(Ref ref) => switch (Platform.operatingSystem) {
  'android' => AndroidBrowserCatalog(),
  'windows' => const WindowsBrowserCatalog(),
  'linux' => LinuxBrowserCatalog(),
  _ => const NoBrowserCatalog(),
};

/// Asked again after any package changes, and on the next visit. Null where
/// the system would not say.
@riverpod
Future<Browsers?> browsers(Ref ref) {
  ref.listen(packageChangesProvider, (_, _) => ref.invalidateSelf());
  return ref.watch(browserCatalogProvider).browsers();
}

/// Not kept alive: stale the moment it is read. Empty without a service.
@riverpod
Future<List<InstalledApp>> runningPrograms(Ref ref) =>
    ref.watch(splitDriverProvider).runningPrograms();

@riverpod
ProgramFiles programFiles(Ref ref) => const IoProgramFiles();

/// Asked only of a chosen program the driver could not apply.
@riverpod
Future<String?> programReplacement(Ref ref, String path) async {
  final installed = await ref.watch(installedAppsProvider.future);
  return findProgramReplacement(
    path,
    ref.watch(programFilesProvider),
    installed: [for (final app in installed) app.packageName],
  );
}

/// Keyed by [programKey]. An unknown path is absent.
@riverpod
Map<String, String> installedNames(Ref ref) => <String, String>{
  for (final app
      in ref.watch(installedAppsProvider).value ?? const <InstalledApp>[])
    programKey(app.packageName): app.label,
};

/// The app's own page on Android, its file in the file manager on a desktop.
@Riverpod(keepAlive: true)
AppShower appShower(Ref ref) => AppShower(ref.watch(systemChannelProvider));

final class AppShower {
  const AppShower(this._channel);

  final SystemChannel _channel;

  /// False when nothing opened. The reason is logged, not shown.
  Future<bool> show(String app) async {
    try {
      return await _channel.showApp(app);
    } on AppFailure catch (failure) {
      _logger.failure('The app was not shown', failure);
      return false;
    }
  }
}

/// Cached for the life of the app: `Image.memory` decodes anew unless handed
/// the same instance. Asked again when its package changes.
@Riverpod(keepAlive: true)
Future<Uint8List?> appIcon(Ref ref, String packageName) {
  ref.listen(packageChangesProvider, (_, change) {
    if (change.value?.packageName == packageName) ref.invalidateSelf();
  });
  return ref.watch(systemChannelProvider).appIcon(packageName, size: 96);
}

/// Remembered, unlike the rest of the menu.
@Riverpod(keepAlive: true)
class ShowSystemApps extends _$ShowSystemApps {
  @override
  bool build() =>
      ref.watch(sharedPreferencesProvider).getBool(_appsShowSystemKey) ?? false;

  Future<void> setShown({required bool shown}) async {
    if (state == shown) return;
    state = shown;
    await ref
        .read(sharedPreferencesProvider)
        .persistBool(_appsShowSystemKey, shown);
  }
}

/// Remembered: a preference about reading, not a filter.
@Riverpod(keepAlive: true)
class AppsViewController extends _$AppsViewController {
  @override
  AppsView build() =>
      enumNamed(
        AppsView.values,
        ref.watch(sharedPreferencesProvider).getString(_appsViewKey),
      ) ??
      AppsView.list;

  Future<void> select(AppsView view) async {
    if (state == view) return;
    state = view;
    await ref
        .read(sharedPreferencesProvider)
        .persistString(_appsViewKey, view.name);
  }
}

/// Matches label and package name. A search and a chosen application pass the
/// system filter. One no longer installed is shown by its package name. [held]
/// do both as well without being chosen.
List<InstalledApp> viewApps(
  List<InstalledApp> apps, {
  required String query,
  required Set<String> chosen,
  AppsShown shown = AppsShown.all,
  AppsOrder order = AppsOrder.name,
  bool showSystem = false,
  Set<String> held = const {},
}) {
  final needle = query.trim().toLowerCase();
  final present = {for (final app in apps) app.packageName};
  final kept = <InstalledApp>[
    for (final app in [
      ...apps,
      for (final package in {...chosen, ...held})
        if (!present.contains(package)) _absent(package),
    ])
      if (needle.isEmpty ||
          app.label.toLowerCase().contains(needle) ||
          app.packageName.toLowerCase().contains(needle))
        if (showSystem ||
            needle.isNotEmpty ||
            !app.isSystem ||
            chosen.contains(app.packageName) ||
            held.contains(app.packageName))
          if (switch (shown) {
            AppsShown.all => true,
            AppsShown.chosen => chosen.contains(app.packageName),
            AppsShown.rest => !chosen.contains(app.packageName),
          })
            app,
  ];

  kept.sort((first, second) {
    if (order == AppsOrder.chosenFirst) {
      final byChoice = _rank(second, chosen).compareTo(_rank(first, chosen));
      if (byChoice != 0) return byChoice;
    }
    return first.label.toLowerCase().compareTo(second.label.toLowerCase());
  });
  return kept;
}

InstalledApp _absent(String package) => InstalledApp(
  packageName: package,
  name: null,
  hasIcon: false,
  isLaunchable: false,
  isSystem: false,
);

int _rank(InstalledApp app, Set<String> chosen) =>
    chosen.contains(app.packageName) ? 1 : 0;

/// The packages sharing a uid, under each of them one list that holds them all.
/// Built from the whole catalogue: one hidden by the system filter is routed
/// all the same.
Map<String, List<InstalledApp>> sharedUidGroups(List<InstalledApp> apps) {
  final byUid = <int, List<InstalledApp>>{};
  for (final app in apps) {
    if (app.uid case final int uid) (byUid[uid] ??= []).add(app);
  }
  return <String, List<InstalledApp>>{
    for (final group in byUid.values)
      if (group.length > 1)
        for (final app in group) app.packageName: group,
  };
}

/// [sharedUidGroups] of what is installed, empty until the list is read.
@riverpod
Map<String, List<InstalledApp>> uidGroups(Ref ref) => sharedUidGroups(
  ref.watch(installedAppsProvider).value ?? const <InstalledApp>[],
);

/// Whether a listed application was installed since the live session's
/// interface was built.
@Riverpod(keepAlive: true)
class AppsBehindController extends _$AppsBehindController {
  @override
  bool build() => false;

  void report({required bool behind}) => state = behind;
}
