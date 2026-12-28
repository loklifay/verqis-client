import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/logging/app_logger.dart';
import '../../data/config/port_range_codec.dart';
import '../../data/config/xray_flavour.dart';
import '../../core/errors.dart';
import '../../data/tunnel/handshake_probe.dart';
import '../../data/tunnel/probe_result.dart';
import '../../data/tunnel/probe_target.dart';
import '../../data/tunnel/port_probe.dart';
import '../../data/tunnel/tunnel_channel_provider.dart';
import '../../data/tunnel/xray_probe_answers.dart';
import '../../domain/connection/connection_variant.dart';
import '../../domain/network/trusted_network.dart';
import '../../domain/server/server.dart';
import '../home/connection_providers.dart';
import '../networks/trusted_networks_providers.dart';
import 'servers_providers.dart';

part 'liveness_providers.g.dart';

/// Keyed by [ConnectionVariant.encode].
@immutable
final class LivenessState {
  const LivenessState({
    this.results = const <String, ProbeResult>{},
    this.machines = const <String, ProbeResult>{},
    this.running = false,
    this.checkedAt,
    this.measuredAt = const <String, DateTime>{},
    this.network,
  });

  static const LivenessState idle = LivenessState();

  final Map<String, ProbeResult> results;

  /// Keyed by server id: the SSH port of a server no entrance of which can be
  /// asked.
  final Map<String, ProbeResult> machines;

  final bool running;

  /// When the last run started, so a run still going throttles the next.
  final DateTime? checkedAt;

  /// When each entrance's answer came: a run of a hundred cores outlasts
  /// [_livenessTrusted], and its start would age the answers it just got.
  final Map<String, DateTime> measuredAt;

  /// The network the answers were measured on, null where this device cannot
  /// say. Another network makes every answer stale.
  final NetworkFingerprint? network;

  ProbeResult? ofVariant(ConnectionVariant variant) =>
      results[variant.encode()];

  /// What a row shows: kept until the device moves to another network, which
  /// [ServerLivenessController.forgetIfMoved] notices.
  ProbeResult? displayOf(String serverId) => ofServer(serverId);

  /// A server is alive if any entrance is, the fastest answer wins. The machine
  /// speaks only where no entrance could be asked.
  ProbeResult? ofServer(String serverId) {
    final best = _servers[serverId];
    return switch (best) {
      null || ProbeUnaskable() => machines[serverId] ?? best,
      _ => best,
    };
  }

  /// The fastest answer of each of [serverIds] its own entrances gave within
  /// [_livenessTrusted]. The machine's port says nothing of the way out.
  Map<String, Duration> freshAnswers(Iterable<String> serverIds) {
    final asked = serverIds.toSet();
    final now = DateTime.now();
    final fastest = <String, Duration>{};
    for (final entrance in results.keys) {
      final answer = _freshAnswer(entrance, now);
      if (answer == null) continue;
      final serverId = ConnectionVariant.decode(entrance)?.serverId;
      if (serverId == null || !asked.contains(serverId)) continue;
      final held = fastest[serverId];
      if (held == null || answer < held) fastest[serverId] = answer;
    }
    return fastest;
  }

  /// By server id, the answer of the very entrance [entrances] name.
  Map<String, Duration> freshAnswersOf(Iterable<ConnectionVariant> entrances) {
    final now = DateTime.now();
    return {
      for (final entrance in entrances)
        entrance.serverId: ?_freshAnswer(entrance.encode(), now),
    };
  }

  Duration? _freshAnswer(String entrance, DateTime now) =>
      switch ((results[entrance], measuredAt[entrance])) {
        (ProbeAnswered(:final perExchange), final at?)
            when now.difference(at) <= _livenessTrusted =>
          perExchange,
        _ => null,
      };

  /// Gathered once per [results] map: every row asks after each answer of a
  /// run, and a state is rebuilt on every answer.
  static final Expando<Map<String, ProbeResult>> _gathered = Expando();

  Map<String, ProbeResult> get _servers =>
      _gathered[results] ??= _gather(results);

  static Map<String, ProbeResult> _gather(Map<String, ProbeResult> results) {
    final best = <String, ProbeResult>{};
    for (final MapEntry(:key, :value) in results.entries) {
      final serverId = ConnectionVariant.decode(key)?.serverId;
      if (serverId == null) continue;
      final known = best[serverId];
      best[serverId] = switch ((known, value)) {
        (null, final found) => found,
        (
          ProbeAnswered(:final perExchange),
          ProbeAnswered(perExchange: final found),
        )
            when found < perExchange =>
          value,
        (final ProbeAnswered held, _) => held,
        (_, ProbeAnswered()) => value,
        (final ProbeSilence held, _) => held,
        (_, ProbeSilence()) => value,
        (final held?, _) => held,
      };
    }
    return best;
  }

  /// Only answers within [_livenessTrusted]: a port range rolls over.
  Set<ConnectionVariant> answeredVariants() {
    final now = DateTime.now();
    return <ConnectionVariant>{
      for (final entrance in results.keys)
        if (_freshAnswer(entrance, now) != null)
          ?ConnectionVariant.decode(entrance),
    };
  }

  LivenessState copyWith({
    Map<String, ProbeResult>? results,
    Map<String, ProbeResult>? machines,
    bool? running,
    DateTime? checkedAt,
    Map<String, DateTime>? measuredAt,
  }) => LivenessState(
    results: results ?? this.results,
    machines: machines ?? this.machines,
    running: running ?? this.running,
    checkedAt: checkedAt ?? this.checkedAt,
    measuredAt: measuredAt ?? this.measuredAt,
    network: network,
  );
}

const Duration _livenessThrottle = Duration(seconds: 30);

/// How long an answer orders the fallback chain, short enough that a rolled
/// over port range is not still trusted.
const Duration _livenessTrusted = Duration(minutes: 5);

/// Each probe holds a socket and an isolate.
const int _livenessParallel = 3;

const Duration _handshakeTimeout = Duration(seconds: 4);

const Duration _portTimeout = Duration(seconds: 4);

/// Each entrance's own: a core is raised first, and the page is asked twice.
const Duration _xrayTimeout = Duration(seconds: 8);

/// Once some entrance answered, a batch waits this many of the slowest answer,
/// since the probe also raises a core and makes two handshakes. Never under
/// [_xrayTimeoutFloor] nor over [_xrayTimeout].
const int _xrayTimeoutPerAnswer = 6;

const Duration _xrayTimeoutFloor = Duration(seconds: 3);

/// XDRIVE polls a remote storage for every answer, so this is the most the service grants.
const Duration _storageXrayTimeout = Duration(seconds: 20);

/// [until] stops the probe where it stands, its socket closed.
typedef ProbeRunner = Future<ProbeResult> Function(
  ProbeTarget target, {
  Future<void>? until,
});

@Riverpod(keepAlive: true)
ProbeRunner probeRunner(Ref ref) {
  final xray = ref.watch(xrayProbeRunnerProvider);
  return (target, {until}) async => switch (target) {
    HandshakeTarget() => probeHandshake(
      host: target.host,
      port: target.port,
      clientPrivateKey: target.clientPrivateKey,
      serverPublicKey: target.serverPublicKey,
      presharedKey: target.presharedKey,
      obfuscation: target.obfuscation,
      timeout: _handshakeTimeout,
      until: until,
    ),
    XrayTarget(:final documents) => bestProbeResult(
      await xray(documents, until: until),
    ),
    SshPortTarget(:final host, :final port) => probeSshPort(
      host: host,
      port: port,
      timeout: _portTimeout,
      until: until,
    ),
    NoProbeTarget(:final reason) => ProbeUnaskable(reason),
  };
}

@Riverpod(keepAlive: true)
int xrayProbeWidth(Ref ref) => xrayProbeBatch;

/// The first batch knows nothing of this network and waits [_xrayTimeout].
@visibleForTesting
Duration xrayBatchTimeout(Duration? slowestAnswer) {
  if (slowestAnswer == null) return _xrayTimeout;
  final scaled = slowestAnswer * _xrayTimeoutPerAnswer;
  if (scaled < _xrayTimeoutFloor) return _xrayTimeoutFloor;
  return scaled > _xrayTimeout ? _xrayTimeout : scaled;
}

typedef XrayProbeRunner = Future<List<ProbeResult>> Function(
  List<String> documents, {
  Duration? timeout,
  bool aroundTunnel,
  Future<void>? until,
});

/// Up to [xrayProbeBatch] documents a call, one answer each. XDRIVE ones go
/// in a call of their own, so a silent neighbour is not waited for as long.
@Riverpod(keepAlive: true)
XrayProbeRunner xrayProbeRunner(Ref ref) {
  final channel = ref.watch(tunnelChannelProvider);

  Future<List<ProbeResult>> ask(
    List<String> documents,
    Duration timeout, {
    required bool aroundTunnel,
    required Future<void>? until,
  }) async {
    if (documents.isEmpty) return const <ProbeResult>[];
    try {
      return await channel.probeXray(
        documents,
        timeout: timeout,
        aroundTunnel: aroundTunnel,
        until: until,
      );
    } on AppFailure catch (failure) {
      return List<ProbeResult>.filled(
        documents.length,
        ProbeUnaskable('$failure'),
      );
    }
  }

  return (documents, {timeout, aroundTunnel = false, until}) async {
    final storage = documents.map(xrayGoesThroughStorage).toList();
    final quick = (await ask(
      [
        for (var i = 0; i < documents.length; i++)
          if (!storage[i]) documents[i],
      ],
      timeout ?? _xrayTimeout,
      aroundTunnel: aroundTunnel,
      until: until,
    )).iterator;
    final slow = (await ask(
      [
        for (var i = 0; i < documents.length; i++)
          if (storage[i]) documents[i],
      ],
      _storageXrayTimeout,
      aroundTunnel: aroundTunnel,
      until: until,
    )).iterator;
    return [
      for (final throughStorage in storage)
        ((throughStorage ? slow : quick)..moveNext()).current,
    ];
  };
}

@Riverpod(keepAlive: true)
class ServerLivenessController extends _$ServerLivenessController {
  static final AppLogger _logger = AppLogger('liveness');

  /// Completed by [cancel], after which the run hears no more answers.
  Completer<void>? _stop;

  @override
  LivenessState build() => LivenessState.idle;

  /// What came stays. Every probe under way is stopped, not only unheard.
  void cancel() {
    final stop = _stop;
    if (!state.running || stop == null || stop.isCompleted) return;
    stop.complete();
    state = state.copyWith(running: false);
  }

  /// Answers measured on another network say nothing of this one.
  Future<void> forgetIfMoved() async {
    final measuredOn = state.network;
    if (state.running || measuredOn == null) return;
    final now = await freshNetworkFingerprint(ref);
    if (now == null || now == measuredOn || state.running) return;
    state = LivenessState.idle;
  }

  /// Does nothing while the tunnel is up: the probe would measure the tunnel.
  /// Without [only], a subscription's servers are left to its own screen.
  /// [aroundTunnel] asks only XRay cores, whose sockets go past the tunnel.
  Future<bool> refresh({
    bool force = false,
    Set<String>? only,
    bool aroundTunnel = false,
    Future<void>? until,
  }) async {
    await forgetIfMoved();
    if (state.running) return false;
    if (!aroundTunnel && !ref.read(connectionStateControllerProvider).isDown) {
      return false;
    }
    final since = state.checkedAt;
    if (!force &&
        since != null &&
        DateTime.now().difference(since) < _livenessThrottle) {
      return false;
    }

    final snapshot = await ref.read(serversControllerProvider.future);
    final subscribed = {
      for (final group in snapshot.catalog.groups)
        if (group.isManaged) ...group.serverIds,
    };
    final servers = [
      for (final server in snapshot.servers)
        if (only?.contains(server.id) ?? !subscribed.contains(server.id))
          server,
    ];
    final plan = aroundTunnel ? _planOf(servers).coresOnly : _planOf(servers);
    // Measuring a part leaves what the rest last answered.
    var earlier = only == null ? LivenessState.idle : state;
    final startedAt = DateTime.now();
    final stop = _stop = Completer<void>();
    unawaited(
      until?.whenComplete(() {
        if (identical(_stop, stop)) cancel();
      }),
    );
    state = LivenessState(
      running: true,
      checkedAt: startedAt,
      results: earlier.results,
      machines: earlier.machines,
      measuredAt: earlier.measuredAt,
      network: earlier.network,
    );
    final network = await freshNetworkFingerprint(ref);
    if (stop.isCompleted) return false;
    if (earlier.network != network) earlier = LivenessState.idle;
    state = LivenessState(
      running: true,
      checkedAt: state.checkedAt,
      results: earlier.results,
      machines: earlier.machines,
      measuredAt: earlier.measuredAt,
      network: network,
    );
    if (plan.isEmpty) {
      state = state.copyWith(running: false);
      return true;
    }

    final probe = ref.read(probeRunnerProvider);
    final found = <String, ProbeResult>{...earlier.results, ...plan.unaskable};
    final machines = <String, ProbeResult>{...earlier.machines};
    state = state.copyWith(results: Map.of(found));

    // A session coming up would be measured instead of the servers.
    bool stillDown() =>
        !stop.isCompleted &&
        (aroundTunnel || ref.read(connectionStateControllerProvider).isDown);
    final raising = aroundTunnel
        ? null
        : ref.listen(connectionStateControllerProvider, (_, status) {
            if (!status.isDown && identical(_stop, stop)) cancel();
          });

    // A batch answers its entrances in one turn, so they go out as one state.
    final answeredAt = <String, DateTime>{};
    var published = true;
    void publish() {
      if (published || !identical(_stop, stop)) return;
      published = true;
      state = state.copyWith(
        results: Map.of(found),
        measuredAt: {...state.measuredAt, ...answeredAt},
      );
      answeredAt.clear();
    }

    void record(_Question question, ProbeResult result) {
      if (!stillDown()) return;
      if (result case ProbeUnaskable(:final reason)) {
        _logger.debug(
          'Nothing to ask ${question.variants.first} with: $reason',
        );
      }
      final now = DateTime.now();
      for (final variant in question.variants) {
        found[variant] = result;
        answeredAt[variant] = now;
      }
      if (!published) return;
      published = false;
      scheduleMicrotask(publish);
    }

    Future<void> ask(_Question question) async =>
        record(question, await probe(question.target, until: stop.future));

    // A lane is one peer: its questions go one after another.
    final jobs = <Future<void> Function()>[
      for (final lane in plan.lanes)
        () async {
          for (final question in lane) {
            if (!stillDown()) return;
            await ask(question);
          }
        },
      for (final MapEntry(key: serverId, value: target)
          in plan.machines.entries)
        () async {
          final answer = await probe(target, until: stop.future);
          if (!stillDown()) return;
          machines[serverId] = answer;
          state = state.copyWith(machines: Map.of(machines));
        },
    ];
    var nextJob = 0;
    Future<void> worker() async {
      while (nextJob < jobs.length && stillDown()) {
        await jobs[nextJob++]();
      }
    }

    // A batch is one core asking its entrances together.
    final xray = ref.read(xrayProbeRunnerProvider);
    final width = ref.read(xrayProbeWidthProvider);
    final xrayAnswers = <ProbeResult>[];
    Duration? slowest;
    final pending = plan.cores;
    var nextPending = 0;
    Future<void> cores() async {
      while (nextPending < pending.length) {
        if (!stillDown()) return;
        final batch = <_Question>[];
        var documents = 0;
        while (nextPending < pending.length &&
            (batch.isEmpty ||
                documents + pending[nextPending].documents.length <= width)) {
          final question = pending[nextPending++];
          documents += question.documents.length;
          batch.add(question);
        }
        final answers = await xray(
          [for (final question in batch) ...question.documents],
          timeout: xrayBatchTimeout(slowest),
          aroundTunnel: aroundTunnel,
          until: stop.future,
        );
        if (stillDown()) xrayAnswers.addAll(answers);
        var next = 0;
        for (final question in batch) {
          final own = answers.sublist(next, next += question.documents.length);
          record(question, bestProbeResult(own));
          for (final answer in own) {
            if (answer case ProbeAnswered(:final perExchange)) {
              final known = slowest;
              if (known == null || perExchange > known) slowest = perExchange;
            }
          }
        }
      }
    }

    try {
      await Future.any([
        Future.wait(<Future<void>>[
          for (var index = 0; index < _livenessParallel; index++) worker(),
          for (var index = 0; index < xrayProbeCallsAtOnce; index++) cores(),
        ]),
        stop.future,
      ]);
    } finally {
      raising?.close();
    }
    if (xrayAnswers.isNotEmpty) _logger.info(xrayProbeSummary(xrayAnswers));
    publish();
    if (stop.isCompleted) return false;
    stop.complete();
    state = state.copyWith(running: false);
    return true;
  }

  /// Two probes racing to one peer get one dropped, so a lane per
  /// [HandshakeTarget.contention]. Rows asking the very same question share
  /// one answer.
  _Plan _planOf(List<Server> servers) {
    final variants = orderConnectionVariants(
      servers,
      entrancesOf: portRangeEntrances,
      chains: false,
    );
    final byServer = <String, Server>{
      for (final server in servers) server.id: server,
    };
    final lanes = <String, List<_Question>>{};
    final cores = <_Question>[];
    final unaskable = <String, ProbeResult>{};
    final asked = <String>{};
    for (final variant in variants) {
      final server = byServer[variant.serverId];
      if (server == null) continue;
      final target = probeTargetFor(server, variant);
      final key = variant.encode();
      if (target case HandshakeTarget(:final contention)) {
        asked.add(server.id);
        final lane = lanes.putIfAbsent(contention, () => <_Question>[]);
        final question = lane.firstWhere(
          (question) => question.asks(target),
          orElse: () {
            final fresh = _Question(target);
            lane.add(fresh);
            return fresh;
          },
        );
        question.variants.add(key);
      } else if (target is XrayTarget) {
        asked.add(server.id);
        cores.add(_Question(target)..variants.add(key));
      } else if (target case NoProbeTarget(:final reason)) {
        unaskable[key] = ProbeUnaskable(reason);
      }
    }
    return _Plan(
      lanes: lanes.values.toList(),
      cores: cores,
      unaskable: unaskable,
      machines: <String, SshPortTarget>{
        for (final server in servers)
          if (!asked.contains(server.id)) server.id: ?sshPortTargetFor(server),
      },
    );
  }
}

/// One line a release log keeps of a run: under an allowlist a silence by name
/// alone and one by name and address point to different causes.
@visibleForTesting
String xrayProbeSummary(List<ProbeResult> answers) {
  var answered = 0;
  var unaskable = 0;
  final silences = <String, int>{};
  for (final answer in answers) {
    switch (answer) {
      case ProbeAnswered():
        answered++;
      case ProbeUnaskable():
        unaskable++;
      case ProbeSilence(:final reason):
        final key = reason ?? 'unknown';
        silences[key] = (silences[key] ?? 0) + 1;
    }
  }
  final silent = silences.values.fold(0, (sum, count) => sum + count);
  final reasons =
      (silences.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
          .map((entry) => '${entry.value} × ${entry.key}')
          .join(', ');
  return 'XRay entrances: $answered answered, $silent silent'
      '${reasons.isEmpty ? '' : ' ($reasons)'}, $unaskable not asked';
}

final class _Question {
  _Question(this.target);

  final ProbeTarget target;

  /// Encoded [ConnectionVariant]s the answer is recorded under.
  final List<String> variants = <String>[];

  List<String> get documents => switch (target) {
    XrayTarget(:final documents) => documents,
    _ => const [],
  };

  bool asks(HandshakeTarget other) => switch (target) {
    HandshakeTarget(
      :final clientPrivateKey,
      :final presharedKey,
      :final obfuscation,
    ) =>
      clientPrivateKey == other.clientPrivateKey &&
          presharedKey == other.presharedKey &&
          jsonEncode(obfuscation) == jsonEncode(other.obfuscation),
    _ => false,
  };
}

final class _Plan {
  const _Plan({
    required this.lanes,
    required this.cores,
    required this.unaskable,
    required this.machines,
  });

  final List<List<_Question>> lanes;
  final List<_Question> cores;
  final Map<String, ProbeResult> unaskable;
  final Map<String, SshPortTarget> machines;

  bool get isEmpty =>
      lanes.isEmpty && cores.isEmpty && unaskable.isEmpty && machines.isEmpty;

  /// What a core asks past the tunnel. A handshake or a port from this process
  /// goes through it.
  _Plan get coresOnly => _Plan(
    lanes: const [],
    cores: cores,
    unaskable: unaskable,
    machines: const {},
  );
}
