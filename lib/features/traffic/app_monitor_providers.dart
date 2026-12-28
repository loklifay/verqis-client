import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../data/desktop/service_providers.dart';
import '../../data/platform/host_capabilities.dart';
import '../../data/platform/platform_providers.dart';
import '../../data/platform/system_channel.dart';
import '../../data/traffic/app_traffic.dart';
import '../../data/traffic/program_path.dart';
import 'apps_providers.dart';

part 'app_monitor_providers.g.dart';

const AppLogger _logger = AppLogger('app-monitor');

/// Not kept alive: the Android source holds the zero its readings count from,
/// and the service stops counting once nobody asks.
@riverpod
AppTrafficSource appTrafficSource(Ref ref) {
  if (hasDesktopService) {
    return ServiceAppTrafficSource(ref.watch(serviceClientProvider));
  }
  if (Platform.isAndroid) {
    return AndroidAppTrafficSource(ref.watch(systemChannelProvider));
  }
  return const UnsupportedAppTrafficSource();
}

@immutable
final class AppTrafficRow {
  const AppTrafficRow({
    required this.owner,
    required this.received,
    required this.sent,
    this.receivedPerSecond,
    this.sentPerSecond,
  });

  final AppTrafficOwner owner;
  final int received;
  final int sent;

  /// Over the time since the reading before, null until there is one.
  final double? receivedPerSecond;
  final double? sentPerSecond;

  int get total => received + sent;
}

sealed class AppMonitorState {
  const AppMonitorState();
}

final class AppMonitorStarting extends AppMonitorState {
  const AppMonitorStarting();
}

final class AppMonitorNeedsAccess extends AppMonitorState {
  const AppMonitorNeedsAccess();
}

final class AppMonitorFailed extends AppMonitorState {
  const AppMonitorFailed(this.failure);

  final AppFailure failure;
}

final class AppMonitorCounting extends AppMonitorState {
  const AppMonitorCounting({required this.since, required this.rows});

  final DateTime since;

  /// In no order: the screen arranges what it shows.
  final List<AppTrafficRow> rows;
}

/// [previous] counts only when it shares the start and the network types of
/// [current]: a count that started over has nothing to subtract from. [elapsed]
/// is the time between their arrivals unless both carry a reading time.
List<AppTrafficRow> appTrafficRows(
  AppTrafficReading current, {
  AppTrafficReading? previous,
  Duration elapsed = Duration.zero,
}) {
  final before =
      previous != null &&
          previous.since == current.since &&
          setEquals(previous.networkTypes, current.networkTypes)
      ? {for (final count in previous.counts) count.owner: count}
      : null;
  final interval = switch ((current.sampledAt, previous?.sampledAt)) {
    (final Duration now, final Duration then) => now - then,
    _ => elapsed,
  };
  final seconds = interval.inMicroseconds / Duration.microsecondsPerSecond;
  double? rate(int now, int? then) =>
      before == null || seconds <= 0 ? null : (now - (then ?? 0)) / seconds;

  return [
    for (final count in current.counts)
      AppTrafficRow(
        owner: count.owner,
        received: count.received,
        sent: count.sent,
        receivedPerSecond: rate(count.received, before?[count.owner]?.received),
        sentPerSecond: rate(count.sent, before?[count.owner]?.sent),
      ),
  ];
}

/// Reads while the screen watches it and is in sight, each reading at least
/// [AppTrafficSource.period] after the end of the one before.
@riverpod
class AppMonitor extends _$AppMonitor {
  AppTrafficReading? _previous;
  final Stopwatch _sincePrevious = Stopwatch();
  Timer? _next;
  bool _rested = true;
  bool _reading = false;
  bool _visible = true;

  @override
  AppMonitorState build() {
    ref.watch(appTrafficSourceProvider);
    _previous = null;
    _rested = true;
    ref.onDispose(() => _next?.cancel());
    unawaited(refresh());
    return const AppMonitorStarting();
  }

  /// A tab kept mounted out of sight stops asking, and the service stops
  /// counting after its idle time.
  void setVisible({required bool visible}) {
    if (visible == _visible) return;
    _visible = visible;
    if (visible) unawaited(refresh());
  }

  /// Also on returning from the page where access is given, which is looked at
  /// before the next reading is due.
  Future<void> refresh() async {
    if (_reading) return;
    _reading = true;
    final source = ref.read(appTrafficSourceProvider);
    try {
      if (await source.needsAccess()) {
        if (ref.mounted) state = const AppMonitorNeedsAccess();
        return;
      }
      if (!ref.mounted) return;
      if (!_rested) {
        if (state is AppMonitorNeedsAccess) state = const AppMonitorStarting();
        return;
      }
      _rested = false;
      _next?.cancel();
      final reading = await source.read();
      if (!ref.mounted) return;
      final rows = appTrafficRows(
        reading,
        previous: _previous,
        elapsed: _sincePrevious.elapsed,
      );
      _previous = reading;
      _sincePrevious
        ..reset()
        ..start();
      state = AppMonitorCounting(since: reading.since, rows: rows);
    } on AppFailure catch (failure) {
      if (!ref.mounted) return;
      // Asked every second, a lasting failure would fill the log.
      if (state case AppMonitorFailed(failure: final known)
          when known == failure) {
        return;
      }
      _logger.failure('App traffic was not read', failure);
      state = AppMonitorFailed(failure);
    } finally {
      _reading = false;
      if (ref.mounted && !(_next?.isActive ?? false)) _askIn(source.period);
    }
  }

  void _askIn(Duration wait) => _next = Timer(wait, () {
    _rested = true;
    if (_visible) unawaited(refresh());
  });

  Future<bool> requestAccess() =>
      ref.read(appTrafficSourceProvider).requestAccess();

  Future<bool> showApp(String app) => ref.read(appShowerProvider).show(app);
}

enum AppMonitorOrder {
  total,
  received,
  sent,
  rate,
  receivedRate,
  sentRate,
  name;

  /// Names run from A, amounts from the largest.
  bool get ascendingFirst => this == name;
}

enum AppMonitorRoute { all, tunnel, bypassing }

/// Whether an app's rate was above zero at the last reading.
enum AppMonitorActivity { all, running, quiet }

/// [throughTunnel] answers for an app as the split list stands now. [query]
/// is looked for in the name and the path or package, in any case.
List<MonitoredApp> arrangeMonitoredApps(
  List<MonitoredApp> apps, {
  required AppMonitorOrder order,
  required AppMonitorRoute route,
  required bool Function(MonitoredApp) throughTunnel,
  bool reversed = false,
  String query = '',
  AppMonitorActivity activity = AppMonitorActivity.all,
}) {
  double rate(AppTrafficRow row) =>
      (row.receivedPerSecond ?? 0) + (row.sentPerSecond ?? 0);
  int compare(MonitoredApp first, MonitoredApp second) {
    final a = first.row;
    final b = second.row;
    return switch (order) {
      AppMonitorOrder.total => a.total.compareTo(b.total),
      AppMonitorOrder.received => a.received.compareTo(b.received),
      AppMonitorOrder.sent => a.sent.compareTo(b.sent),
      AppMonitorOrder.rate => rate(a).compareTo(rate(b)),
      AppMonitorOrder.receivedRate => (a.receivedPerSecond ?? 0).compareTo(
        b.receivedPerSecond ?? 0,
      ),
      AppMonitorOrder.sentRate => (a.sentPerSecond ?? 0).compareTo(
        b.sentPerSecond ?? 0,
      ),
      AppMonitorOrder.name => first.app.label.toLowerCase().compareTo(
        second.app.label.toLowerCase(),
      ),
    };
  }

  final ascending = order.ascendingFirst != reversed;
  final needle = query.trim().toLowerCase();
  return [
    for (final app in apps)
      if (switch (route) {
            AppMonitorRoute.all => true,
            AppMonitorRoute.tunnel => throughTunnel(app),
            AppMonitorRoute.bypassing => !throughTunnel(app),
          } &&
          switch (activity) {
            AppMonitorActivity.all => true,
            AppMonitorActivity.running => app.running,
            AppMonitorActivity.quiet => !app.running,
          } &&
          (needle.isEmpty ||
              app.app.label.toLowerCase().contains(needle) ||
              app.app.packageName.toLowerCase().contains(needle)))
        app,
  ]..sort((first, second) {
    // The sort is not stable, so ties are broken to keep rows in place.
    final ordered = compare(first, second);
    if (ordered != 0) return ascending ? ordered : -ordered;
    final busier = second.row.total.compareTo(first.row.total);
    if (busier != 0) return busier;
    return first.app.packageName.compareTo(second.app.packageName);
  });
}

@immutable
final class MonitoredApp {
  const MonitoredApp({
    required this.app,
    required this.row,
    this.sharing = const [],
  });

  final InstalledApp app;

  /// The other packages of its Android uid: the bytes and the route are of all
  /// of them.
  final List<InstalledApp> sharing;
  final AppTrafficRow row;

  Set<String> get packages => {
    app.packageName,
    for (final other in sharing) other.packageName,
  };

  bool get running =>
      (row.receivedPerSecond ?? 0) + (row.sentPerSecond ?? 0) > 0;

  bool get sandboxed => switch (row.owner) {
    ProgramOwner(:final sandboxed) => sandboxed,
    UidOwner() => false,
  };
}

/// A uid no installed package carries — the system's own, tethering, a
/// removed app — has nothing the list could name, and is left out.
@riverpod
List<MonitoredApp> monitoredApps(Ref ref) {
  final rows = switch (ref.watch(appMonitorProvider)) {
    AppMonitorCounting(:final rows) => rows,
    _ => const <AppTrafficRow>[],
  };
  final representatives = ref.watch(uidRepresentativesProvider);
  final groups = ref.watch(uidGroupsProvider);
  final names = ref.watch(installedNamesProvider);

  return [
    for (final row in rows)
      if (switch (row.owner) {
            UidOwner(:final uid) => representatives[uid],
            ProgramOwner(:final path, :final name) => InstalledApp(
              packageName: path,
              name: names[programKey(path)] ?? name,
              hasIcon: true,
              isLaunchable: true,
              isSystem: false,
            ),
          }
          case final InstalledApp app)
        MonitoredApp(
          app: app,
          row: row,
          sharing: [
            for (final other
                in groups[app.packageName] ?? const <InstalledApp>[])
              if (other.packageName != app.packageName) other,
          ],
        ),
  ];
}

/// What each app took since [since], by [programKey] of the package or the
/// program path. Read once when the list opens.
@immutable
final class AppUsage {
  const AppUsage({required this.since, required this.bytes});

  static final AppUsage none = AppUsage(
    since: DateTime.fromMillisecondsSinceEpoch(0),
    bytes: const {},
  );

  final DateTime since;
  final Map<String, int> bytes;

  int? of(String app) => bytes[programKey(app)];
}

/// Asks nobody for access: a list that needs a permission granted elsewhere
/// shows no figures rather than a prompt.
@riverpod
Future<AppUsage> appUsage(Ref ref) async {
  final source = ref.watch(appTrafficSourceProvider);
  try {
    if (await source.needsAccess()) return AppUsage.none;
    final reading = await source.read();
    final installed = await ref.watch(installedAppsProvider.future);
    final byUid = <int, List<String>>{};
    for (final app in installed) {
      if (app.uid case final int uid) {
        (byUid[uid] ??= []).add(programKey(app.packageName));
      }
    }
    return AppUsage(
      since: reading.since,
      bytes: {
        for (final count in reading.counts)
          for (final key in switch (count.owner) {
            ProgramOwner(:final path) => [programKey(path)],
            UidOwner(:final uid) => byUid[uid] ?? const <String>[],
          })
            key: count.received + count.sent,
      },
    );
  } on AppFailure catch (failure) {
    _logger.failure('App usage was not read for the list', failure);
    return AppUsage.none;
  }
}

/// The [representativeOf] of each uid, chosen when the installed list changes
/// rather than at every reading of the counters.
@riverpod
Map<int, InstalledApp> uidRepresentatives(Ref ref) {
  final installed =
      ref.watch(installedAppsProvider).value ?? const <InstalledApp>[];
  final byUid = <int, List<InstalledApp>>{};
  for (final app in installed) {
    if (app.uid case final int uid) (byUid[uid] ??= []).add(app);
  }
  return {
    for (final MapEntry(key: uid, value: sharing) in byUid.entries)
      uid: ?representativeOf(sharing),
  };
}

/// What a person would recognise among the packages of one shared user.
@visibleForTesting
InstalledApp? representativeOf(List<InstalledApp>? sharing) {
  if (sharing == null || sharing.isEmpty) return null;
  int rank(InstalledApp app) =>
      (app.isLaunchable ? 0 : 2) + (app.isSystem ? 1 : 0);
  return ([...sharing]..sort((first, second) {
        final byRank = rank(first).compareTo(rank(second));
        return byRank != 0 ? byRank : first.label.compareTo(second.label);
      }))
      .first;
}
