import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/theme/theme_providers.dart';
import '../../core/logging/app_logger.dart';
import '../../data/settings/cached_preference_reader.dart';
import '../../data/settings/preference_keys.dart';
import '../../data/settings/session_preferences.dart';
import '../../data/tunnel/tunnel_channel.dart';
import '../../data/tunnel/tunnel_channel_provider.dart';
import '../../domain/network/trusted_network.dart';
import '../../domain/traffic/dpi_auto_name.dart';
import '../../domain/traffic/dpi_network_rungs.dart';
import '../../data/settings/preference_writes.dart';
import '../../data/traffic/dpi_network_rungs_codec.dart';
import '../../data/traffic/dpi_presets.dart';
import '../networks/trusted_networks_providers.dart';
import '../settings/settings_providers.dart';

part 'dpi_auto_providers.g.dart';

const Set<String> dpiAutoPreferenceKeys = <String>{
  dpiAutoNamesKey,
  dpiNetworkRungsKey,
  dpiManualNamesKey,
};

/// Upper bound of the learned names list.
const int dpiAutoNamesLimit = 256;

/// How long a forgotten name is not taken back from the session's reports: a
/// sample read before the session forgot it still carries it, and the session
/// takes two dead flows to learn it anew.
const Duration _dpiForgottenGrace = Duration(seconds: 10);

const AppLogger _logger = AppLogger('dpi-auto');

/// Kept here because the router lives for one session. The session reports its
/// whole list, so a sample nobody heard loses nothing.
@Riverpod(keepAlive: true)
class DpiAutoNamesController extends _$DpiAutoNamesController {
  @override
  List<DpiAutoName> build() => storedDpiAutoNames(
    CachedPreferenceReader(ref.watch(sharedPreferencesProvider)),
  );

  /// Names forgotten moments ago, and when.
  final Map<String, DateTime> _forgotten = {};

  /// A name held on a different rung of the same path is replaced, so the climb
  /// resumes there. Each path of a name is held apart.
  Future<void> observe(List<String> lines) async {
    if (lines.isEmpty) return;

    final heard = DateTime.now();
    _forgotten.removeWhere(
      (_, at) => heard.difference(at) >= _dpiForgottenGrace,
    );
    final reported = [
      for (final line in lines)
        if (DpiAutoName.parse(line) case final learned
            when !_forgotten.containsKey(learned.name))
          learned,
    ];
    final marks = dpiClimbMarks(
      dpiClimbOf(ref.read(dpiClimbOrderControllerProvider)),
    );
    final known = {
      for (final learned in state) learned.key: learned.onClimb(marks),
    };
    if (reported.every(
      (learned) =>
          known[learned.key]?.rung == learned.rung &&
          known[learned.key]?.source == learned.source &&
          known[learned.key]?.frozen == learned.frozen,
    )) {
      return;
    }

    final now = DateTime.now();
    final fingerprint = await freshNetworkFingerprint(ref);
    if (!ref.mounted) return;
    final network = fingerprint?.toString();
    final fresh = {for (final learned in reported) learned.key: learned};
    DpiAutoName moved(DpiAutoName fresh) => DpiAutoName(
      fresh.name,
      rung: fresh.rung,
      climbedAt: now,
      strategy:
          fresh.strategy ??
          (fresh.rung > 0 && fresh.rung < marks.length
              ? marks[fresh.rung]
              : null),
      network: network,
      path: fresh.path,
      source: fresh.source,
      frozen: fresh.frozen,
    );
    // Source and frozen state change without a climb.
    DpiAutoName resourced(DpiAutoName held, DpiAutoName fresh) => DpiAutoName(
      held.name,
      rung: held.rung,
      climbedAt: held.climbedAt,
      strategy: held.strategy,
      network: held.network,
      path: held.path,
      source: fresh.source,
      frozen: fresh.frozen,
    );
    final updated = _bounded([
      for (final learned in state)
        switch (fresh[learned.key]) {
          final DpiAutoName report
              when report.rung != known[learned.key]?.rung =>
            moved(report),
          final DpiAutoName report
              when report.source != learned.source ||
                  report.frozen != learned.frozen =>
            resourced(learned, report),
          _ => learned,
        },
      for (final learned in reported)
        if (!known.containsKey(learned.key))
          learned.rung == 0 ? learned : moved(learned),
    ]);

    state = updated;
    await _persist(updated);
    if (fingerprint == null || !ref.mounted) return;
    await ref.read(dpiNetworkRungsControllerProvider.notifier).record(
      fingerprint,
      [
        for (final learned in updated)
          if (learned.network == network && learned.climbedAt == now ||
              !known.containsKey(learned.key))
            learned,
      ],
      now,
    );
  }

  /// The first [dpiAutoNamesLimit] names, with every path each holds.
  static List<DpiAutoName> _bounded(List<DpiAutoName> names) {
    final kept = <String>{};
    return [
      for (final learned in names)
        if (kept.contains(learned.name) ||
            kept.length < dpiAutoNamesLimit && kept.add(learned.name))
          learned,
    ];
  }

  /// One name off the list here and in the running session, the rest stay.
  /// Answers with what went, for [restore], or null where the name was not held.
  Future<DpiForgottenName?> forget(String name) async {
    final taken = [
      for (final (index, known) in state.indexed)
        if (known.name == name) (index, known),
    ];
    if (taken.isEmpty) return null;

    state = [
      for (final known in state)
        if (known.name != name) known,
    ];
    _forgotten[name] = DateTime.now();
    await _persist(state);
    final rungs = await ref
        .read(dpiNetworkRungsControllerProvider.notifier)
        .forget(name);
    await _forgetRunning((channel) => channel.forgetAutoBypassName(name));
    return (name: name, names: taken, rungs: rungs);
  }

  /// [forgotten] back in its places. The running session has let the name go
  /// and learns it anew. The next one starts from what is restored here.
  Future<void> restore(DpiForgottenName forgotten) async {
    _forgotten.remove(forgotten.name);
    final held = {for (final known in state) known.key};
    final restored = [...state];
    for (final (index, learned) in forgotten.names) {
      if (held.contains(learned.key)) continue;
      restored.insert(index.clamp(0, restored.length), learned);
    }
    state = _bounded(restored);
    await _persist(state);
    await ref
        .read(dpiNetworkRungsControllerProvider.notifier)
        .restore(forgotten.rungs);
  }

  /// Empties the list here and in the running session.
  Future<void> clear() async {
    final now = DateTime.now();
    for (final known in state) {
      _forgotten[known.name] = now;
    }
    if (state.isNotEmpty) {
      state = const [];
      await _persist(const []);
    }
    await ref.read(dpiNetworkRungsControllerProvider.notifier).clear();
    await _forgetRunning((channel) => channel.forgetAutoBypass());
  }

  Future<void> _forgetRunning(
    Future<void> Function(TunnelChannel channel) forget,
  ) async {
    try {
      await forget(ref.read(tunnelChannelProvider));
    } on Exception catch (error, stackTrace) {
      _logger.warning(
        'Failed to clear the list of a live session',
        error,
        stackTrace,
      );
    }
  }

  Future<void> _persist(List<DpiAutoName> names) async {
    await ref.read(sharedPreferencesProvider).persistStringList(
      dpiAutoNamesKey,
      [for (final learned in names) learned.line],
    );
  }
}

/// The rungs of the learned names per network. Recorded where the list is,
/// so a rung the session reports is filed under the network it was read on.
@Riverpod(keepAlive: true)
class DpiNetworkRungsController extends _$DpiNetworkRungsController {
  @override
  DpiNetworkRungs build() => storedDpiNetworkRungs(
    CachedPreferenceReader(ref.watch(sharedPreferencesProvider)),
  );

  Future<void> record(
    NetworkFingerprint network,
    List<DpiAutoName> moved,
    DateTime now,
  ) => _store(state.record(network, moved, now).prunedAt(now));

  /// Answers with what went, for [restore].
  Future<DpiNetworkRungs> forget(String name) async {
    final taken = state.only(name);
    await _store(state.without(name));
    return taken;
  }

  Future<void> restore(DpiNetworkRungs taken) => _store(state.joined(taken));

  Future<void> clear() => _store(const DpiNetworkRungs());

  Future<void> _store(DpiNetworkRungs next) async {
    if (next == state) return;
    state = next;
    await ref
        .read(sharedPreferencesProvider)
        .persistStringList(dpiNetworkRungsKey, encodeDpiNetworkRungs(next));
  }
}

/// A learned name taken off the list: each path at the place it stood, and
/// its rungs on the networks that held it.
typedef DpiForgottenName = ({
  String name,
  List<(int, DpiAutoName)> names,
  DpiNetworkRungs rungs,
});

enum DpiManualAdd { added, invalid, full }

/// Names written by hand. Unlike the learned ones they act in a session with
/// no server whether or not it learns, and nothing but a person removes them.
@Riverpod(keepAlive: true)
class DpiManualNamesController extends _$DpiManualNamesController {
  @override
  List<String> build() => storedDpiManualNames(
    CachedPreferenceReader(ref.watch(sharedPreferencesProvider)),
  );

  Future<DpiManualAdd> add(String text) async {
    final name = dpiSiteName(text);
    if (name == null) return DpiManualAdd.invalid;
    if (state.contains(name)) return DpiManualAdd.added;
    if (state.length >= dpiAutoNamesLimit) return DpiManualAdd.full;

    await _store([name, ...state]);
    return DpiManualAdd.added;
  }

  /// Answers with the place the name stood, for [restore], or null where it
  /// was not on the list.
  Future<int?> remove(String name) async {
    final at = state.indexOf(name);
    if (at < 0) return null;
    await _store([
      for (final known in state)
        if (known != name) known,
    ]);
    return at;
  }

  /// [name] back at [at], unless it was written again meanwhile.
  Future<void> restore(String name, int at) async {
    if (state.contains(name) || state.length >= dpiAutoNamesLimit) return;
    await _store([...state]..insert(at.clamp(0, state.length), name));
  }

  Future<void> clear() => _store(const []);

  Future<void> _store(List<String> names) async {
    state = names;
    await ref
        .read(sharedPreferencesProvider)
        .persistStringList(dpiManualNamesKey, names);
  }
}
