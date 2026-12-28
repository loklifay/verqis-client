import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/theme/theme_providers.dart';
import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../data/config/second_obfuscation.dart';
import '../../data/config/awg_autotune.dart';
import '../../data/config/awg_overhead.dart';
import '../../data/config/awg_tuning_journal.dart';
import '../../data/install/install_foreground.dart';
import '../../data/install/tunnel_emitter.dart';
import '../../data/install/obfuscation_rotation.dart';
import '../../data/install/tunnel_download.dart';
import '../../data/platform/platform_providers.dart';
import '../../data/ssh/server_session.dart';
import '../../data/ssh/ssh_session.dart';
import '../../data/storage/storage_providers.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/network/trusted_network.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/server.dart';
import '../home/connection_fallback_providers.dart';
import '../home/connection_providers.dart';
import '../networks/trusted_networks_providers.dart';
import 'obfuscation_providers.dart';
import 'servers_providers.dart';
import '../../data/settings/preference_writes.dart';

part 'autotune_providers.g.dart';

const AppLogger _logger = AppLogger('autotune');

const String _tuningCriteriaKey = 'awg.tuning.criteria';

const Set<String> tuningPreferenceKeys = <String>{_tuningCriteriaKey};

const Duration _watchTick = Duration(milliseconds: 250);

enum TuningPhase { idle, preparing, measuring, repeating, applying, restoring }

@immutable
final class TuningProgress {
  const TuningProgress({
    this.phase = TuningPhase.idle,
    this.results = const <TuningResult>[],
    this.total = 0,
    this.current,
    this.outcome,
    this.failure,
  });

  static const TuningProgress idle = TuningProgress();

  final TuningPhase phase;

  final List<TuningResult> results;

  /// Zero before there is a plan.
  final int total;

  final TuningCandidate? current;

  final TuningOutcome? outcome;

  final AppFailure? failure;

  bool get isRunning => phase != TuningPhase.idle;

  int get done => results.length;

  TuningProgress copyWith({
    TuningPhase? phase,
    List<TuningResult>? results,
    int? total,
    TuningCandidate? current,
    TuningOutcome? outcome,
    AppFailure? failure,
  }) => TuningProgress(
    phase: phase ?? this.phase,
    results: results ?? this.results,
    total: total ?? this.total,
    current: current ?? this.current,
    outcome: outcome ?? this.outcome,
    failure: failure ?? this.failure,
  );
}

/// How long a candidate is given to shake hands: the measured threshold.
/// The run and its time estimate read it here alike.
@riverpod
Duration tuningRiseWindow(Ref ref) =>
    ref.watch(handshakeThresholdControllerProvider).value;

/// The config a candidate set raises. Built here so the settings it watches
/// do not rebuild the run and wipe its progress. [settings] is JSON: a family key by value.
@riverpod
Map<String, Object?>? tuningCandidateConfig(
  Ref ref,
  String serverId,
  String containerName,
  String settings,
) {
  final server = ref
      .watch(serversControllerProvider)
      .value
      ?.servers
      .withId(serverId);
  final container = server?.tunnelContainerNamed(containerName);
  final decoded = jsonDecode(settings);
  if (server == null || container == null || decoded is! Map<String, Object?>) {
    return null;
  }
  final onSet = server.withContainer(containerOnSet(container, decoded));
  return switch (tunnelConfigOf(ref, onSet, containerName: containerName)) {
    Success(:final value) => value,
    Failure() => null,
  };
}

@Riverpod(keepAlive: true)
TunnelDownloader tunnelDownloader(Ref ref) => const HttpTunnelDownloader();

@Riverpod(keepAlive: true)
class TuningCriteriaController extends _$TuningCriteriaController {
  @override
  TuningCriteria build() => TuningCriteria.decode(
    ref.watch(sharedPreferencesProvider).getString(_tuningCriteriaKey),
  );

  Future<void> set(TuningCriteria criteria) async {
    if (state == criteria) return;
    state = criteria;
    await ref
        .read(sharedPreferencesProvider)
        .persistString(_tuningCriteriaKey, criteria.encode());
  }
}

@riverpod
class TuningJournalController extends _$TuningJournalController {
  @override
  Future<TuningJournal> build() async {
    final loaded = await (await _repository()).load();
    return switch (loaded) {
      Success(:final value) => value,
      Failure() => TuningJournal.empty,
    };
  }

  Future<void> record(String serverId, String containerName, TuningRun run) =>
      _edit((journal) => journal.recorded(serverId, containerName, run));

  Future<void> clear(String serverId, String containerName) =>
      _edit((journal) => journal.cleared(serverId, containerName));

  Future<void> _edit(TuningJournal Function(TuningJournal journal) change) =>
      keepingAlive(ref, () async {
        final journal = change(await future);
        state = AsyncData(journal);
        final written = await (await _repository()).save(journal);
        if (written case Failure(:final failure)) {
          _logger.failure('Could not store the tuning journal', failure);
        }
      });

  Future<TuningJournalRepository> _repository() async =>
      TuningJournalRepository(await ref.read(awgTuningStoreProvider.future));
}

/// The one run that may cycle the tunnel, held until its cleanup has ended.
/// Two runs would raise and drop the same VPN.
@Riverpod(keepAlive: true)
class TuningOwner extends _$TuningOwner {
  @override
  Object? build() => null;

  bool claim(Object run) {
    if (state != null) return false;
    state = run;
    return true;
  }

  void release(Object run) {
    if (identical(state, run)) state = null;
  }
}

/// Owns the tunnel for the whole run: rolling a set over needs it down,
/// measuring needs it up, so it cycles per candidate.
@riverpod
class ObfuscationTuningController extends _$ObfuscationTuningController {
  /// Checked between steps: a run interrupted mid-write must still put the
  /// original back.
  bool _stopping = false;

  @override
  TuningProgress build(String serverId, String containerName) =>
      TuningProgress.idle;

  /// Puts back the original set, not the best found: the last candidate may never have been judged.
  /// Too late once the winner is being applied.
  void stop() {
    if (state.phase != TuningPhase.applying) _stopping = true;
  }

  Future<void> start({required InstallNotice notice}) async {
    if (state.isRunning) return;
    final owner = ref.read(tuningOwnerProvider.notifier);
    if (!owner.claim(this)) {
      _logger.info('Another run holds the tunnel; this one does not start');
      return;
    }
    try {
      await _own(notice);
    } finally {
      owner.release(this);
    }
  }

  Future<void> _own(InstallNotice notice) async {
    final server = _server();
    final container = server?.tunnelContainerNamed(containerName);
    final docker = container?.container;
    if (server == null || container == null || docker == null) {
      state = const TuningProgress(
        failure: ConfigFailure(ConfigFailureReason.missing),
      );
      return;
    }

    _stopping = false;
    // Keeps the fallback chain and autoconnect from raising tunnels mid-run.
    ref.read(obfuscationTuningActiveProvider.notifier).report(active: true);
    final held = ref.keepAlive();
    final foreground = ref.read(installForegroundProvider);
    await foreground.show(
      title: notice.title,
      text: notice.running,
      step: 0,
      steps: 0,
    );

    final criteria = ref.read(tuningCriteriaControllerProvider);
    Map<String, Object?>? original;
    var applied = false;

    try {
      state = const TuningProgress(phase: TuningPhase.preparing);
      await _standDown(server);

      final captured = await _withSession(
        server,
        (session) => readServerObfuscation(session: session, container: docker),
      );
      original = captured;
      final probe = await _withSession(
        server,
        (session) => raiseTunnelEmitter(session: session, container: docker),
      );
      if (probe == null) {
        _logger.warning('No emitter on the server; speed will not be measured');
      }

      final results = await _run(
        server: server,
        container: container,
        docker: docker,
        criteria: criteria,
        current: captured,
        probe: probe,
        notice: notice,
        foreground: foreground,
      );

      final judged = chooseWinner(results);
      if (judged.winner case final winner? when !_stopping) {
        applied = await _apply(winner);
      }
      final outcome = _stopping
          ? const TuningOutcome(refusal: TuningRefusal.stopped)
          : judged;
      await _record(results, outcome);
      if (ref.mounted) {
        state = state.copyWith(phase: TuningPhase.idle, outcome: outcome);
      }
    } on AppFailure catch (failure) {
      _logger.failure('The run did not finish', failure);
      if (ref.mounted) {
        state = state.copyWith(phase: TuningPhase.idle, failure: failure);
      }
    } finally {
      if (!applied && original != null) {
        await _restore(server, docker, original);
      }
      await _sweep(server, docker);
      ref.read(obfuscationTuningActiveProvider.notifier).report(active: false);
      await foreground.stop();
      await _raiseAgain();
      // Last: restoring and sweeping are phases the screen shows.
      if (ref.mounted) state = state.copyWith(phase: TuningPhase.idle);
      held.close();
    }
  }

  Future<List<TuningResult>> _run({
    required Server server,
    required ContainerConfig container,
    required DockerContainer docker,
    required TuningCriteria criteria,

    required Map<String, Object?> current,
    required Uri? probe,
    required InstallNotice notice,
    required InstallForeground foreground,
  }) async {
    final results = <TuningResult>[...state.results];

    final presets = await planPresets(
      current: current,
      criteria: criteria,
      container: docker,
    );
    if (presets.length < 2) {
      state = state.copyWith(total: presets.length);
      return results;
    }

    state = state.copyWith(phase: TuningPhase.measuring, total: presets.length);
    await _measureEach(
      presets,
      into: results,
      server: server,
      container: container,
      docker: docker,
      criteria: criteria,
      probe: probe,
      notice: notice,
      foreground: foreground,
      total: presets.length,
    );
    if (_stopping) return results;

    final leader = chooseWinner(results).winner ?? _bestOf(results);
    if (leader == null || _stopping) return results;

    final descent = await planDescent(
      winner: leader.candidate.settings,
      criteria: criteria,
      container: docker,
    );
    state = state.copyWith(
      total: presets.length + descent.length + repeatedRunCount,
    );

    await _measureEach(
      descent,
      into: results,
      server: server,
      container: container,
      docker: docker,
      criteria: criteria,
      probe: probe,
      notice: notice,
      foreground: foreground,
      total: state.total,
    );
    if (_stopping) return results;

    return _repeatFinalists(
      server: server,
      container: container,
      docker: docker,
      criteria: criteria,
      probe: probe,
      notice: notice,
      foreground: foreground,
      results: results,
    );
  }

  /// A set already applied when stopped is undone by the caller.
  Future<void> _measureEach(
    List<TuningCandidate> candidates, {
    required List<TuningResult> into,
    required Server server,
    required ContainerConfig container,
    required DockerContainer docker,
    required TuningCriteria criteria,
    required Uri? probe,
    required InstallNotice notice,
    required InstallForeground foreground,
    required int total,
  }) async {
    for (final candidate in candidates) {
      if (_stopping) return;
      into.add(
        await _measure(
          server: server,
          container: container,
          docker: docker,
          candidate: candidate,
          criteria: criteria,
          probe: probe,
          notice: notice,
          foreground: foreground,
          total: total,
        ),
      );
    }
  }

  /// One sample from a channel whose spread is half its throughput does not measure the set.
  Future<List<TuningResult>> _repeatFinalists({
    required Server server,
    required ContainerConfig container,
    required DockerContainer docker,
    required TuningCriteria criteria,
    required Uri? probe,
    required InstallNotice notice,
    required InstallForeground foreground,
    required List<TuningResult> results,
  }) async {
    if (probe == null) return results;
    final ranked = [...results]
      ..sort((a, b) => compareMeasurements(a.measurement, b.measurement));
    final repeat = ranked
        .where((result) => result.measurement.rose)
        .take(repeatedRunCount)
        .toList();
    if (repeat.length < 2) return results;

    state = state.copyWith(phase: TuningPhase.repeating);
    final folded = <TuningResult>[...results];
    for (final finalist in repeat) {
      if (_stopping) return folded;
      final again = await _measure(
        server: server,
        container: container,
        docker: docker,
        candidate: finalist.candidate,
        criteria: criteria,
        probe: probe,
        notice: notice,
        foreground: foreground,
        total: state.total,
        record: false,
      );
      final sample = again.measurement.speed;
      if (sample == null) continue;

      final index = folded.indexOf(finalist);
      if (index < 0) continue;
      folded[index] = TuningResult(
        candidate: finalist.candidate,
        measurement: finalist.measurement.withSpeed(sample),
      );
      state = state.copyWith(results: folded);
    }
    return folded;
  }

  Future<TuningResult> _measure({
    required Server server,
    required ContainerConfig container,
    required DockerContainer docker,
    required TuningCandidate candidate,
    required TuningCriteria criteria,
    required Uri? probe,
    required InstallNotice notice,
    required InstallForeground foreground,
    required int total,
    bool record = true,
  }) async {
    state = state.copyWith(current: candidate);
    await foreground.show(
      title: notice.title,
      text: notice.running,
      step: state.done + 1,
      steps: total,
    );

    final overhead = awgObfuscationOverhead(candidate.settings);
    var measurement = CandidateMeasurement(overhead: overhead);

    try {
      // A fresh session per candidate: a held one is re-routed into the tunnel and loses its path.
      final applied = await _withSession(
        server,
        (session) => applyServerObfuscation(
          session: session,
          container: docker,
          settings: candidate.settings,
        ),
      );

      final config = _configOn(server, container, applied);
      if (config != null) {
        measurement = await _watch(
          config: config,
          criteria: criteria,
          probe: probe,
          overhead: overhead,
        );
      }
    } on ServerFailure catch (failure) {
      _logger.failure('The engine refused a candidate', failure);
    } finally {
      await ref.read(connectionStateControllerProvider.notifier).standDown();
    }

    final result = TuningResult(candidate: candidate, measurement: measurement);
    if (record) {
      state = state.copyWith(results: <TuningResult>[...state.results, result]);
    }
    return result;
  }

  Future<CandidateMeasurement> _watch({
    required Map<String, Object?> config,
    required TuningCriteria criteria,
    required Uri? probe,
    required AwgOverhead overhead,
  }) async {
    final connection = ref.read(connectionStateControllerProvider.notifier);
    final raisedAt = DateTime.now();
    await connection.raiseForMeasurement(config);

    final rise = await _awaitRise(raisedAt);
    if (rise == null) return CandidateMeasurement(overhead: overhead);

    final held = await _awaitHold(criteria.holdWindow);
    if (!held || probe == null) {
      return CandidateMeasurement(overhead: overhead, rise: rise, held: held);
    }

    final sample = await ref
        .read(tunnelDownloaderProvider)
        .pull(probe, limit: speedWindow);
    return CandidateMeasurement(
      overhead: overhead,
      rise: rise,
      held: true,
      speeds: <double>[if (sample != null) sample.megabitsPerSecond],
    );
  }

  /// Null when there never was one. The handshake is the evidence: counters
  /// move outwards long before the far end agrees to talk.
  Future<Duration?> _awaitRise(DateTime raisedAt) async {
    final deadline = ref.read(tuningRiseWindowProvider);
    while (DateTime.now().difference(raisedAt) < deadline) {
      if (_stopping) return null;
      if (ref.read(tunnelStatisticsControllerProvider).lastHandshake != null) {
        return DateTime.now().difference(raisedAt);
      }
      if (ref.read(connectionStateControllerProvider) ==
          ConnectionStatus.failed) {
        return null;
      }
      await Future<void>.delayed(_watchTick);
    }
    return null;
  }

  /// A rekey is not a failure: only leaving [ConnectionStatus.connected] counts.
  Future<bool> _awaitHold(Duration window) async {
    final until = DateTime.now().add(window);
    while (DateTime.now().isBefore(until)) {
      if (_stopping) return false;
      if (ref.read(connectionStateControllerProvider) !=
          ConnectionStatus.connected) {
        return false;
      }
      await Future<void>.delayed(_watchTick);
    }
    return ref.read(tunnelStatisticsControllerProvider).lastHandshake != null;
  }

  Map<String, Object?>? _configOn(
    Server server,
    ContainerConfig container,
    Map<String, Object?> settings,
  ) => ref.read(
    tuningCandidateConfigProvider(
      server.id,
      container.containerName,
      jsonEncode(settings),
    ),
  );

  /// False for a run stopped before the write. A refusal of the server ends the
  /// run as a failure, since the set named the best is not on it.
  Future<bool> _apply(TuningResult winner) async {
    // Loaded first: a controller that has not read the server yet marks nobody stale.
    final rotation = obfuscationControllerProvider(serverId, containerName);
    await ref.read(rotation.future);
    if (_stopping) return false;

    state = state.copyWith(phase: TuningPhase.applying);
    final rolled = await ref
        .read(rotation.notifier)
        .apply(winner.candidate.settings);
    if (rolled case Failure(:final failure)) throw failure;
    return true;
  }

  Future<void> _restore(
    Server server,
    DockerContainer docker,
    Map<String, Object?> original,
  ) async {
    if (ref.mounted) state = state.copyWith(phase: TuningPhase.restoring);
    try {
      await _withSession(
        server,
        (session) => applyServerObfuscation(
          session: session,
          container: docker,
          settings: original,
        ),
      );
    } on AppFailure catch (failure) {
      _logger.error('The original set could not be put back', failure);
    }
  }

  Future<void> _sweep(Server server, DockerContainer docker) async {
    try {
      await _withSession(
        server,
        (session) => dropTunnelEmitter(session: session, container: docker),
      );
    } on AppFailure catch (failure) {
      _logger.failure('The emitter was left on the server', failure);
    }
  }

  Future<void> _record(
    List<TuningResult> results,
    TuningOutcome outcome,
  ) async {
    if (results.isEmpty) return;
    final network = await _network();
    final winner = outcome.winner;

    await ref
        .read(tuningJournalControllerProvider.notifier)
        .record(
          serverId,
          containerName,
          TuningRun(
            at: DateTime.now(),
            networkStamp: network?.fingerprint.toString(),
            networkName: network?.name,
            refusal: outcome.refusal,
            entries: <TuningEntry>[
              for (final result in results)
                TuningEntry(
                  kind: result.candidate.kind,
                  preset: result.candidate.preset,
                  detail: result.candidate.detail,
                  rose: result.measurement.rose,
                  rise: result.measurement.rise,
                  held: result.measurement.held,
                  speed: result.measurement.speed,
                  overheadPerPacket: result.measurement.overhead.perPacket,
                  overheadPerHandshake:
                      result.measurement.overhead.perHandshake,
                  winner: identical(result, winner),
                ),
            ],
          ),
        );
  }

  Future<ObservedNetwork?> _network() async {
    try {
      ref.invalidate(currentNetworkProvider);
      return await ref.read(currentNetworkProvider.future);
    } on Object catch (error, stackTrace) {
      _logger.warning(
        'The network would not say what it is',
        error,
        stackTrace,
      );
      return null;
    }
  }

  TuningResult? _bestOf(List<TuningResult> results) {
    final rose = results.where((result) => result.measurement.rose).toList()
      ..sort((a, b) => compareMeasurements(a.measurement, b.measurement));
    return rose.isEmpty ? null : rose.first;
  }

  Future<T> _withSession<T>(
    Server server,
    Future<T> Function(SshSession session) action,
  ) => withServerSession(ref, server, action);

  Future<void> _standDown(Server server) async {
    final connection = ref.read(connectionStateControllerProvider);
    if (connection == ConnectionStatus.disconnected ||
        connection == ConnectionStatus.failed) {
      return;
    }
    await ref.read(connectionStateControllerProvider.notifier).standDown();
  }

  Future<void> _raiseAgain() async {
    if (ref.read(activeServerProvider) == null) return;
    await ref.read(connectionFallbackControllerProvider.notifier).connect();
  }

  Server? _server() =>
      ref.read(serversControllerProvider).value?.servers.withId(serverId);
}
