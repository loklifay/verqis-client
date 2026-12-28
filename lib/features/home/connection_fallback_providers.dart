import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/theme/theme_providers.dart';
import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../data/config/config_keys.dart';
import '../../data/config/second_obfuscation.dart';
import '../../data/config/port_range_codec.dart';
import '../../data/config/xray_dpi.dart';
import '../../data/config/xray_flavour.dart';
import '../../data/network/last_good_codec.dart';
import '../../data/network/trusted_networks_codec.dart';
import '../../data/network/variant_strikes_codec.dart';
import '../../data/settings/preference_keys.dart';
import '../../data/settings/cached_preference_reader.dart';
import '../../data/settings/session_preferences.dart';
import '../../domain/connection/connection_fallback.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/connection/connection_variant.dart';
import '../../domain/connection/handshake_threshold.dart';
import '../../domain/connection/last_good_variants.dart';
import '../../domain/connection/session_terms.dart';
import '../../domain/connection/variant_strikes.dart';
import '../../domain/network/trusted_network.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../core/result.dart';
import '../../domain/server/fallback_scope.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_catalog.dart';
import '../../domain/server/subscription.dart';
import '../networks/trusted_networks_providers.dart';
import '../servers/liveness_providers.dart';
import '../servers/servers_providers.dart';
import '../servers/subscription_providers.dart';
import '../settings/settings_providers.dart';
import 'connection_providers.dart';
import 'next_attempt_providers.dart';
import 'live_reconfigure_providers.dart';
import 'tunnel_silence_providers.dart';
import '../../data/settings/preference_writes.dart';
import '../../data/tunnel/probe_result.dart';
import '../../data/tunnel/probe_target.dart';
import '../../data/tunnel/tunnel_channel.dart';
import '../../data/tunnel/xray_probe_answers.dart';
import '../../data/tunnel/tunnel_channel_provider.dart';

part 'connection_fallback_providers.g.dart';

const AppLogger _logger = AppLogger('fallback');

const String _lastGoodVariantKey = 'connection.lastGoodVariant';
const String _lastGoodByNetworkKey = 'connection.lastGoodByNetwork';
const String _struckByNetworkKey = 'connection.struckByNetwork';

const Set<String> connectionPreferenceKeys = <String>{
  _lastGoodVariantKey,
  _lastGoodByNetworkKey,
  _struckByNetworkKey,
  firstAnswersKey,
};

/// The ways in and the servers a walk from [server] would try under [scope],
/// laid out as the chain lays them out.
({int ways, int servers}) fallbackReach(
  ServersState servers,
  Server server,
  FallbackScope scope,
) {
  final variants = orderConnectionVariants(
    serversWithinFallback(
      servers.servers,
      servers.catalog,
      server.copyWith(fallbackScope: scope),
    ),
    activeServerId: server.id,
    entrancesOf: portRangeEntrances,
    cutsHandshake: containerAcceptsHandshakeCut,
  );
  return (
    ways: variants.length,
    servers: {for (final variant in variants) variant.serverId}.length,
  );
}

/// Doubled after every failure up to [_longestDelay]: a tight retry loop is a
/// shape on the wire.
const Duration _firstDelay = Duration(seconds: 2);
const Duration _longestDelay = Duration(seconds: 30);

/// Walks off a silent way in until a person acts. A server that is gone answers
/// none of them.
const int _walksOffSilentLimit = 3;

/// Silence of a way in after which it may be skipped by hand.
const Duration _skipOfferedAfter = Duration(seconds: 10);

/// Between two asks of one subscription after a walk ran out.
const Duration _refetchSpacing = Duration(minutes: 5);

/// A chain waiting between two ways in shows as connecting, not disconnected,
/// and so does a session whose routes are still going in: it carries nothing yet.
@Riverpod(keepAlive: true)
ConnectionStatus displayedConnectionStatus(Ref ref) {
  final status = ref.watch(connectionStateControllerProvider);
  if (status == ConnectionStatus.connected &&
      !ref.watch(sessionSettledProvider)) {
    return ConnectionStatus.connecting;
  }
  if (!ref.watch(connectionFallbackControllerProvider).isRunning) return status;
  return switch (status) {
    ConnectionStatus.disconnected ||
    ConnectionStatus.failed => ConnectionStatus.connecting,
    _ => status,
  };
}

@Riverpod(keepAlive: true)
class HandshakeThresholdController extends _$HandshakeThresholdController {
  @override
  HandshakeThreshold build() => storedHandshakeThreshold(
    CachedPreferenceReader(ref.watch(sharedPreferencesProvider)),
  );

  /// Failures are not recorded: they say nothing about how long rising takes.
  Future<void> record(Duration rise) async {
    final updated = state.withRise(rise);
    if (identical(updated, state)) return;
    state = updated;
    await ref
        .read(sharedPreferencesProvider)
        .persistStringList(firstAnswersKey, updated.encode());
  }
}

/// Monotonic, so a corrected wall clock is not measured as a slow rise.
@Riverpod(keepAlive: true)
Duration Function() riseClock(Ref ref) {
  final clock = Stopwatch()..start();
  return () => clock.elapsed;
}

@Riverpod(keepAlive: true)
class LastGoodVariantController extends _$LastGoodVariantController {
  @override
  LastGoodVariants build() {
    final preferences = ref.watch(sharedPreferencesProvider);
    return LastGoodVariants(
      anywhere: ConnectionVariant.decode(
        preferences.getString(_lastGoodVariantKey),
      ),
      byNetwork: decodeLastGoodByNetwork(
        preferences.getStringList(_lastGoodByNetworkKey),
      ),
    );
  }

  Future<void> remember(
    ConnectionVariant variant, {
    NetworkFingerprint? network,
  }) async {
    final updated = state.remembered(variant, network: network);
    if (identical(updated, state)) return;
    state = updated;
    final preferences = ref.read(sharedPreferencesProvider);
    await preferences.persistString(_lastGoodVariantKey, variant.encode());
    if (network == null) return;
    await preferences.persistStringList(
      _lastGoodByNetworkKey,
      encodeLastGoodByNetwork(updated.byNetwork),
    );
  }
}

@Riverpod(keepAlive: true)
class VariantStrikesController extends _$VariantStrikesController {
  @override
  VariantStrikes build() => decodeVariantStrikes(
    ref.watch(sharedPreferencesProvider).getStringList(_struckByNetworkKey),
  );

  /// Nothing is struck where the network cannot be read: a way in blocked on
  /// a train would be held back at home.
  Future<void> strike(
    NetworkFingerprint? network, {
    Iterable<ConnectionVariant> variants = const [],
    Iterable<String> servers = const [],
  }) async {
    if (network == null) return;
    final updated = state.struck(
      network,
      variants: variants,
      servers: servers,
      now: DateTime.now(),
    );
    if (identical(updated, state)) return;
    state = updated;
    await ref
        .read(sharedPreferencesProvider)
        .persistStringList(_struckByNetworkKey, encodeVariantStrikes(updated));
  }

  /// [answers] without the servers struck on [network], unless that leaves
  /// none to pick.
  Map<String, Duration> unstruck(
    Map<String, Duration> answers,
    NetworkFingerprint? network,
  ) {
    final struck = state.serversOn(network, DateTime.now());
    final clear = <String, Duration>{
      for (final MapEntry(:key, :value) in answers.entries)
        if (!struck.contains(key)) key: value,
    };
    return clear.isEmpty ? answers : clear;
  }
}

/// The padded request, its handshake through the entrance and four seconds
/// of stall the read waits before it calls the answer frozen.
const Duration _freezeTimeout = Duration(seconds: 12);

/// Answers already on their way when the first came: one batch of cores
/// answers at once, handshakes a moment apart.
const Duration _pickGrace = Duration(seconds: 1);

/// Whether the session's own server leaves a question past the tunnel
/// unanswered, false where nothing could ask. Beside a selector the counters do not tell.
Future<bool> ownServerSilent(Ref ref) async {
  final running = ref.read(runningTunnelConfigProvider);
  final documents = running == null
      ? const <String>[]
      : sessionProbeDocuments(running);
  if (documents.isEmpty) return false;
  try {
    final answers = await ref.read(xrayProbeRunnerProvider)(
      documents,
      aroundTunnel: true,
    );
    return bestProbeResult(answers) is ProbeSilence;
  } on Object catch (error) {
    _logger.warning('The server of the session could not be asked: $error');
    return false;
  }
}

/// Walks every way in, in order, and owns only that policy. The tunnel belongs
/// to [ConnectionStateController], so the button and the tray call this one.
@Riverpod(keepAlive: true)
class ConnectionFallbackController extends _$ConnectionFallbackController {
  Timer? _window;
  Timer? _delay;
  Timer? _settle;
  Timer? _skipOffer;

  /// On [riseClockProvider].
  Duration _raisedAt = Duration.zero;

  /// How long the first answer took. Null while there is none, or where it
  /// came only after the device had been silent for the whole window, and
  /// inside where the network moved before it.
  Future<Duration?>? _rise;

  /// A session outside any walk is up only to have its [_rise] measured.
  bool _timesAlone = false;

  bool _answered = false;

  /// Silence both ways is a device with nothing to send, not a failed tunnel.
  bool _asked = false;

  bool _selectorsAnswer = false;

  /// So the disconnect the chain itself caused is not read as a failure.
  bool _switching = false;

  /// Automatic walks since the last session that held, which alone clears it.
  int _rounds = 0;

  /// Tells a tunnel that fell, worth another walk, from one that never came up,
  /// whose failure is already on the screen.
  bool _held = false;

  Future<NetworkFingerprint?> _raisedOn = Future.value();

  /// By failed way in of this walk, the network it failed on. Null where the
  /// network moved under the attempt or could not be read.
  Map<ConnectionVariant, Future<NetworkFingerprint?>> _failedOn = {};

  /// The order of this walk for a network, null where the network has no say.
  List<ConnectionVariant> Function(NetworkFingerprint? network)? _orderFor;

  /// The network [_orderFor] was last asked for.
  NetworkFingerprint? _orderedFor;

  /// The server [_pickFastest] chose, whose activation is not a person's.
  String? _picked;

  /// Servers left for staying silent, kept out of the pick until a person
  /// connects or disconnects.
  final Set<String> _silent = <String>{};

  /// What the service said last, so only a turn to silence moves.
  bool _unanswered = false;

  /// The stops asked for that the service counted last, null until it says.
  int? _stops;

  /// From a person's connect until its first way in is raised.
  bool _starting = false;

  /// The way in the last walk settled on, none for a session raised elsewhere.
  ConnectionVariant? _settledOn;

  /// From a person's connect until a way in holds: the platform is left one
  /// spare way per connect, and the walks after it are this window's alone.
  bool _byPerson = false;

  /// Walks off a silent way in since a person connected or disconnected.
  int _walksOffSilent = 0;

  /// Moves on every stop and every connect, so one still reading the servers,
  /// the network or the measurements raises nothing once it returns.
  int _generation = 0;

  /// Moves on every raise, so a late check answers only the attempt it asked
  /// about, even when the next one raised the same way in.
  int _attempt = 0;

  SessionTerms _terms = const SessionTerms();

  /// The stop [_waitForNetwork] asked, whose echo says nobody stopped the walk.
  bool _loweredForNetwork = false;

  /// Ends the measuring [_firstAnswers] waits on, and the run it started.
  Completer<void>? _measuring;

  /// By subscription, until it may be asked again after a walk ran out.
  final Map<String, Timer> _refetched = {};

  /// The subscription asked after the walk ran out, while its answer is due.
  String? _refetching;

  @override
  FallbackState build() {
    ref.listen<ConnectionStatus>(
      connectionStateControllerProvider,
      (_, next) => _onStatus(next),
    );
    // Android counts no stops. This hears one before [_onStatus] clears the flag.
    ref.listen<bool>(stopAskedControllerProvider, (_, asked) {
      if (asked &&
          state.phase == FallbackPhase.offline &&
          !_loweredForNetwork) {
        stop();
      }
    });
    ref.listen<TunnelStatistics>(
      tunnelStatisticsControllerProvider,
      (_, next) => _onSample(next),
    );
    ref.listen<ConnectingStage>(
      connectingStageControllerProvider,
      (previous, next) => _onStage(previous, next),
    );
    // A choice that followed a way in the chain raised is not a person's.
    ref.listen(activeServerProvider, (previous, next) {
      if (previous?.id == next?.id) return;
      if (next?.id != null && next?.id == _picked) {
        _picked = null;
        return;
      }
      if (ref
          .read(connectionStateControllerProvider.notifier)
          .carries(next?.id)) {
        return;
      }
      stop();
    });
    // The channel, as a listener sleeps with the screens and drops a silence.
    final statuses = ref
        .watch(tunnelChannelProvider)
        .status
        .listen(_onTunnelStatus, onError: _ignoreFailure);
    ref.onDispose(statuses.cancel);
    listenSelf(
      (_, next) => ref
          .read(countedDecisionsProvider.notifier)
          .report(
            CountedDecision.wayIn,
            open: switch (next.phase) {
              FallbackPhase.trying || FallbackPhase.waiting => true,
              _ => false,
            },
          ),
    );
    ref.onDispose(_dropTimers);
    ref.onDispose(() {
      for (final timer in _refetched.values) {
        timer.cancel();
      }
    });
    return FallbackState.idle;
  }

  /// A running chain shows as connecting whatever the tunnel is doing between
  /// two ways in, so pressing it cancels. Only a person toggles, which holds
  /// the network rules where the device stands.
  Future<void> toggle() {
    unawaited(holdNetworkRules());
    if (state.isRunning) return disconnect();
    switch (ref.read(connectionStateControllerProvider)) {
      case ConnectionStatus.disconnected:
      case ConnectionStatus.failed:
        return connect();
      case ConnectionStatus.connecting:
      case ConnectionStatus.connected:
        return disconnect();
      case ConnectionStatus.disconnecting:
        return Future<void>.value();
    }
  }

  /// The try the button counts down to, made now.
  Future<void> retryNow() {
    unawaited(holdNetworkRules());
    if (state.phase == FallbackPhase.waiting ||
        state.phase == FallbackPhase.trying) {
      if (_switching) return Future<void>.value();
      _cancelTimers();
      return _raiseCurrent();
    }
    // A start the service waits with is `connecting`, which a connect is refused over.
    if (_isUpOrComing) {
      return ref.read(connectionStateControllerProvider.notifier).reconnect();
    }
    return connect();
  }

  /// Leaves [variant] for the next way in without judging it. A press that
  /// came after the walk had moved on does nothing.
  void skip(ConnectionVariant variant) {
    if (state.phase != FallbackPhase.trying ||
        _switching ||
        state.current != variant ||
        !state.hasNext) {
      return;
    }
    _cancelTimers();
    _moveOn(TriedVariant(variant, VariantFailure.skipped));
    unawaited(_raiseCurrent());
  }

  /// A person chose, so the service leaves the server alone in this network.
  Future<void> holdNetworkRules() async {
    try {
      await ref.read(tunnelChannelProvider).holdNetworkRules();
    } on AppFailure catch (failure) {
      _logger.failure('The network rules were not held', failure);
    }
  }

  /// Stops the tunnel and drops what the platform keeps to raise it without
  /// the application. False when something of it stayed.
  Future<bool> forgetSession() async {
    await disconnect();
    try {
      await ref.read(tunnelChannelProvider).forgetSession();
      return true;
    } on AppFailure catch (failure) {
      _logger.failure('The platform kept the session', failure);
      return false;
    }
  }

  Future<void> connect() async {
    final generation = ++_generation;
    _rounds = 0;
    _held = false;
    _refetching = null;
    _silent.clear();
    _settledOn = null;
    _walksOffSilent = 0;
    _byPerson = true;
    _starting = true;
    try {
      if (!await _pickFastest() || generation != _generation) return;
      if (!_isUpOrComing &&
          !await ref
              .read(connectionStateControllerProvider.notifier)
              .prepare()) {
        return;
      }
      if (generation != _generation) return;
      await _walk();
    } finally {
      if (generation == _generation) _starting = false;
    }
  }

  /// False when somebody stopped it while the servers were measured, so a
  /// late answer raises nothing.
  Future<bool> _pickFastest() async {
    final generation = _generation;
    _picked = null;
    if (state.isRunning || _isUpOrComing) return true;
    final servers = await ref.read(serversControllerProvider.future);
    final active = servers.activeServer;
    if (active == null || !_connectsFastest(servers, active)) return true;
    final group = servers.catalog.groupOf(active.id);
    if (group == null) return true;
    final measured = await _answersHere(_candidatesOf(group, servers));
    if (measured == null || generation != _generation) return false;
    final pick = fastestServer(
      ref
          .read(variantStrikesControllerProvider.notifier)
          .unstruck(measured.answers, measured.network),
      current: active.id,
    );
    if (pick == null || pick == active.id) return true;
    _logger.info('Connecting the fastest server of the subscription');
    _picked = pick;
    await ref.read(serversControllerProvider.notifier).activate(pick);
    return true;
  }

  /// What [candidates] answer on the network the device stands on. Answers a
  /// change of network ran over are measured again once and then dropped. Null
  /// once called off, by [beforeMeasuring] too.
  Future<({Map<String, Duration> answers, NetworkFingerprint? network})?>
  _answersHere(
    Set<String> candidates, {
    bool aroundTunnel = false,
    Future<bool> Function()? beforeMeasuring,
  }) async {
    final liveness = ref.read(serverLivenessControllerProvider.notifier);
    for (var repeated = false; ; repeated = true) {
      var generation = _generation;
      await liveness.forgetIfMoved();
      if (!ref.mounted || generation != _generation) return null;
      var answers = ref
          .read(serverLivenessControllerProvider)
          .freshAnswers(candidates);
      if (answers.isEmpty) {
        if (beforeMeasuring != null && !await beforeMeasuring()) return null;
        generation = _generation;
        state = const FallbackState(phase: FallbackPhase.picking);
        answers = await _firstAnswers(
          liveness,
          candidates,
          aroundTunnel: aroundTunnel,
        );
        if (state.phase != FallbackPhase.picking) return null;
        state = FallbackState.idle;
      }
      final network = await freshNetworkFingerprint(ref);
      if (!ref.mounted || generation != _generation) return null;
      final measuredOn = ref.read(serverLivenessControllerProvider).network;
      if (network == null || measuredOn == null || network == measuredOn) {
        return (answers: answers, network: network);
      }
      if (repeated) {
        return (answers: const <String, Duration>{}, network: network);
      }
    }
  }

  Set<String> _candidatesOf(ServerGroup group, ServersState servers) => {
    for (final id in group.serverIds)
      if (servers.servers.withId(id) case final server?
          when !server.hidden && !_silent.contains(id))
        id,
  };

  void _onTunnelStatus(TunnelStatus status) {
    final stopped = _stoppedSince(_stops, status.stops);
    _stops = status.stops;
    // A tunnel already down does not change its status.
    if (stopped && _starting) {
      unawaited(disconnect());
    } else if (stopped &&
        (state.phase == FallbackPhase.offline ||
            state.phase == FallbackPhase.picking)) {
      stop();
    }
    // The desktop service is still reconnecting when it says so.
    final unanswered =
        status.unanswered &&
        (status.status == ConnectionStatus.connected ||
            status.status == ConnectionStatus.connecting);
    final turned = unanswered && !_unanswered;
    _unanswered = unanswered;
    if (!turned) return;
    unawaited(
      _leaveSilent().catchError((Object error) {
        _logger.warning('Leaving a silent server failed: $error');
      }),
    );
  }

  static bool _stoppedSince(int? before, int? now) =>
      before != null && now != null && now > before;

  Future<void> _leaveSilent() async {
    final servers = await ref.read(serversControllerProvider.future);
    final active = servers.activeServer;
    if (active == null || !ref.read(reconnectControllerProvider)) return;
    if (_connectsFastest(servers, active)) return _moveOffSilent();
    return _walkOffSilent(servers, active);
  }

  /// A server held to its own ways in is not left for a faster one.
  bool _connectsFastest(ServersState servers, Server server) =>
      server.fallbackScope != FallbackScope.server &&
      servers.catalog.groupOf(server.id)?.subscription?.pick ==
          SubscriptionPick.fastest;

  /// A server the person chose leaves only the way in that went silent: its
  /// other ways in come first, and that one last rather than not at all.
  Future<void> _walkOffSilent(ServersState servers, Server active) async {
    final settled = _carriedWay;
    if (settled == null ||
        settled.serverId != active.id ||
        state.isRunning ||
        _walksOffSilent >= _walksOffSilentLimit ||
        ref.read(obfuscationTuningActiveProvider)) {
      return;
    }
    final ways = ref.read(connectionFallbackEnabledControllerProvider)
        ? orderConnectionVariants(
            [active],
            activeServerId: active.id,
            entrancesOf: portRangeEntrances,
            cutsHandshake: containerAcceptsHandshakeCut,
            answered: ref
                .read(serverLivenessControllerProvider)
                .answeredVariants(),
          )
        : _chosenWays(active, settled: settled);
    final others = [
      for (final variant in ways)
        if (variant != settled) variant,
    ];
    if (others.isEmpty) return;
    final generation = _generation;
    final network = await freshNetworkFingerprint(ref);
    if (state.isRunning ||
        _carriedWay != settled ||
        generation != _generation ||
        !ref.read(reconnectControllerProvider)) {
      return;
    }
    _walksOffSilent++;
    _terms = SessionTerms(
      anchorServerId:
          ref.read(sessionTermsControllerProvider).anchorOf(active.id) ??
          active.id,
      answers: freshSelectorAnswers(ref),
    );
    _failedOn = {settled: Future.value(network)};
    _orderFor = null;
    _logger.info('Leaving a silent way in for the rest of its server');
    _cancelTimers();
    _switching = false;
    state = FallbackState(
      phase: FallbackPhase.trying,
      variants: [...others, settled],
      leftSilent: settled,
    );
    await _raiseCurrent();
  }

  /// The platform may have left the settled way for the spare one, and a window
  /// opened later settled on none.
  ConnectionVariant? get _carriedWay {
    final way = ref.read(sessionWayProvider);
    if (way.variant case final variant?) return variant;
    final moved =
        ref.read(runningSessionControllerProvider)?.movedByNetwork ?? false;
    final active = ref.read(activeServerProvider);
    // A network's rule took the session off the way the last walk settled on.
    return moved && active != null && active.id == way.serverId
        ? chosenWayOf(active)
        : _settledOn;
  }

  /// [ConnectionStateController] reports the failure, this one only moves.
  void _ignoreFailure(Object _) {}

  /// The service reconnected and still heard nothing back. A subscription that
  /// connects its fastest takes the next one rather than the same server
  /// again.
  Future<void> _moveOffSilent() async {
    if (state.isRunning) return;
    final servers = await ref.read(serversControllerProvider.future);
    final active = servers.activeServer;
    if (active == null) return;
    final group = servers.catalog.groupOf(active.id);
    if (group == null || !_connectsFastest(servers, active)) return;
    _silent.add(active.id);
    final candidates = _candidatesOf(group, servers);
    if (candidates.isEmpty) return;
    final tunnel = ref.read(connectionStateControllerProvider.notifier);
    // Through the silent session every server reads as dead, so only cores that dial past it stay.
    final aroundTunnel = [
      active.id,
      ...candidates,
    ].every((id) => _carriesXray(servers.servers.withId(id)));
    var wentDown = false;
    final stops = _stops;
    final silentOn = await freshNetworkFingerprint(ref);
    final measured = await _answersHere(
      candidates,
      aroundTunnel: aroundTunnel,
      beforeMeasuring: () async {
        if (aroundTunnel || wentDown) return true;
        if (!ref.read(reconnectControllerProvider)) return false;
        wentDown = true;
        await tunnel.standDown();
        return true;
      },
    );
    if (measured == null || !ref.mounted || state.isRunning) return;
    // Stopped from another client mid-measurement: the session stays down.
    if (wentDown && _stops != stops) return;
    final (:answers, :network) = measured;
    final strikes = ref.read(variantStrikesControllerProvider.notifier);
    final leaves = ref.read(reconnectControllerProvider);
    // Another server answered on this network, so the silence was this one's.
    if (leaves &&
        answers.isNotEmpty &&
        (silentOn == null || silentOn == network)) {
      unawaited(strikes.strike(network, servers: [active.id]));
    }
    final pick = leaves
        ? fastestServer(strikes.unstruck(answers, network))
        : null;
    if (pick != null) {
      _logger.info('Leaving a silent server for the next fastest');
      _picked = pick;
      final activated = await ref
          .read(serversControllerProvider.notifier)
          .activate(pick);
      if (activated case Failure(:final failure)) {
        _picked = null;
        _logger.warning('The next fastest server was not taken: $failure');
      } else if (!wentDown) {
        // The choice listener flushes with a frame, and a folded app draws none.
        await tunnel.followActiveServer(rollBack: false);
        return;
      }
    }
    // Asked again: a stop may also have come while the choice was stored.
    if (wentDown && _stops == stops) await tunnel.connect();
  }

  bool _carriesXray(Server? server) =>
      server?.defaultContainer?.protocolConfig is XrayProtocolConfig;

  /// The first answers rather than the whole run: a provider's hundred and
  /// fifty would keep the button waiting for minutes. The rest stops itself
  /// once the session starts to come up.
  Future<Map<String, Duration>> _firstAnswers(
    ServerLivenessController liveness,
    Set<String> candidates, {
    bool aroundTunnel = false,
  }) async {
    final done = _measuring = Completer<void>();
    void finish() {
      if (!done.isCompleted) done.complete();
    }

    Timer? grace;
    final watching = ref.listen(serverLivenessControllerProvider, (_, next) {
      if (grace == null && next.freshAnswers(candidates).isNotEmpty) {
        grace = Timer(_pickGrace, finish);
      }
    });
    unawaited(
      liveness
          .refresh(
            force: true,
            only: candidates,
            aroundTunnel: aroundTunnel,
            until: done.future,
          )
          .catchError((Object error) {
            _logger.warning('Measuring the subscription failed: $error');
            return false;
          })
          .whenComplete(finish),
    );
    try {
      await done.future;
    } finally {
      watching.close();
      grace?.cancel();
    }
    return ref.read(serverLivenessControllerProvider).freshAnswers(candidates);
  }

  /// [again] is for the same choice of a person, whose profile stays. The ways
  /// into the [renewed] servers go first, inside the scope as everything else.
  Future<void> _walk({
    bool again = false,
    Set<String> renewed = const {},
  }) async {
    final generation = _generation;
    if (state.isRunning) return;
    if (ref.read(obfuscationTuningActiveProvider)) return;
    final tunnel = ref.read(connectionStateControllerProvider.notifier);
    if (_isUpOrComing) return;
    final fallback = ref.read(connectionFallbackEnabledControllerProvider);
    if (!fallback &&
        _chosenWays(ref.read(serversControllerProvider).value?.activeServer)
            .isEmpty) {
      return _raiseAlone();
    }
    final (servers, network) = await (
      ref.read(serversControllerProvider.future),
      freshNetworkFingerprint(ref),
    ).wait;
    if (_isUpOrComing || state.isRunning || generation != _generation) return;
    _failedOn = {};
    _terms = SessionTerms(
      anchorServerId:
          (again ? _terms.anchorServerId : null) ?? servers.activeServer?.id,
      answers: freshSelectorAnswers(ref),
    );

    _orderFor = fallback ? _orderOf(servers, renewed) : null;
    _orderedFor = network;
    final variants =
        _orderFor?.call(network) ?? _chosenWays(servers.activeServer);
    _cancelTimers();
    _switching = false;
    state = FallbackState(phase: FallbackPhase.trying, variants: variants);

    if (variants.isEmpty) {
      state = FallbackState.idle;
      await tunnel.connect();
      return;
    }
    if (_offline) {
      _waitForNetwork();
      return;
    }
    await _raiseCurrent();
  }

  /// The ports are drawn once, so another order is one of the same ways in.
  List<ConnectionVariant> Function(NetworkFingerprint? network) _orderOf(
    ServersState servers,
    Set<String> renewed,
  ) {
    final entrances = Map<ContainerConfig, List<int>>.identity();
    return (network) {
      final ordered = orderConnectionVariants(
        serversWithinFallback(
          servers.servers,
          servers.catalog,
          servers.activeServer,
        ),
        activeServerId: servers.activeServer?.id,
        lastGood: ref.read(lastGoodVariantControllerProvider).on(network),
        entrancesOf: (container) =>
            entrances[container] ??= portRangeEntrances(container),
        cutsHandshake: containerAcceptsHandshakeCut,
        answered: ref.read(serverLivenessControllerProvider).answeredVariants(),
        struck: ref
            .read(variantStrikesControllerProvider)
            .variantsOn(network, DateTime.now()),
      );
      return [
        for (final variant in ordered)
          if (renewed.contains(variant.serverId)) variant,
        for (final variant in ordered)
          if (!renewed.contains(variant.serverId)) variant,
      ];
    };
  }

  /// The one attempt of a connect with no walk, followed only for its [_rise].
  Future<void> _raiseAlone() async {
    final generation = _generation;
    _cancelTimers();
    await ref.read(connectionStateControllerProvider.notifier).connect();
    // A session found up already was not raised here and has no beginning.
    if (generation != _generation ||
        !_isUpOrComing ||
        ref.read(runningTunnelConfigProvider) == null) {
      return;
    }
    _markRaised();
    _answered = false;
    _timesAlone = true;
    ref
        .read(countedDecisionsProvider.notifier)
        .report(CountedDecision.rise, open: true);
    _armWindow();
  }

  void _stopTimingAlone() {
    if (!_timesAlone) return;
    _timesAlone = false;
    ref
        .read(countedDecisionsProvider.notifier)
        .report(CountedDecision.rise, open: false);
  }

  /// The walk with the fallback off: the chosen way in, its spare entry and its
  /// second set, all by the port [settled] entered by.
  List<ConnectionVariant> _chosenWays(
    Server? active, {
    ConnectionVariant? settled,
  }) {
    final chosen = active?.defaultContainer;
    if (active == null || chosen == null || !chosen.isConnectable) {
      return const [];
    }
    final entered = settled?.containerName == chosen.containerName
        ? settled?.endpoint
        : null;
    final endpoint =
        entered ?? portRangeEntrances(chosen).firstOrNull?.toString();
    final twins = [
      if (chosen.throughSpareEntry != null)
        ConnectionVariant(
          serverId: active.id,
          containerName: chosen.containerName,
          endpoint: endpoint,
          entrance: chosenEntranceOf(chosen),
          viaSpareEntry: true,
        ),
      if (chosen.secondObfuscation != null)
        ConnectionVariant(
          serverId: active.id,
          containerName: chosen.containerName,
          endpoint: endpoint,
          secondSet: true,
        ),
    ];
    if (twins.isEmpty) return const [];
    return [?chosenWayOf(active, endpoint: endpoint), ...twins];
  }

  Future<void> disconnect() async {
    _forgetWalk();
    await ref.read(connectionStateControllerProvider.notifier).disconnect();
  }

  /// [disconnect] for a tunnel already down, with a try ahead of it or the
  /// network still closed.
  Future<Result<void>> giveUp() {
    _forgetWalk();
    return ref.read(connectionStateControllerProvider.notifier).giveUp();
  }

  void _forgetWalk() {
    stop();
    _silent.clear();
    _settledOn = null;
    _walksOffSilent = 0;
  }

  void stop() {
    _generation++;
    _starting = false;
    _rounds = 0;
    _held = false;
    _refetching = null;
    _loweredForNetwork = false;
    _cancelTimers();
    if (_measuring case final measuring? when !measuring.isCompleted) {
      measuring.complete();
    }
    if (state.phase == FallbackPhase.idle) return;
    state = FallbackState.idle;
  }

  bool get _isUpOrComing =>
      switch (ref.read(connectionStateControllerProvider)) {
        ConnectionStatus.connecting || ConnectionStatus.connected => true,
        _ => false,
      };

  Duration get _threshold =>
      ref.read(handshakeThresholdControllerProvider).value;

  bool get _offline =>
      ref.read(networkReachabilityControllerProvider).isOffline;

  void _onStatus(ConnectionStatus status) {
    if (_switching) return;
    if (_loweredForNetwork &&
        state.phase == FallbackPhase.offline &&
        status == ConnectionStatus.disconnected) {
      _loweredForNetwork = false;
      return;
    }
    // From the tray, the console or another client: a person, not a way in.
    if (ref.read(stopAskedControllerProvider) || _refusedHere(status)) {
      stop();
      return;
    }
    if (!state.isRunning) {
      if (_timesAlone && status.isDown) _cancelTimers();
      if (status == ConnectionStatus.failed) _walkAgainAfterFailure();
      return;
    }
    switch (status) {
      case ConnectionStatus.failed:
        _fail(VariantFailure.refused);
      case ConnectionStatus.disconnected:
        if (state.phase == FallbackPhase.trying) {
          _fail(_answered ? VariantFailure.flapped : VariantFailure.refused);
        }
      case ConnectionStatus.connected:
      case ConnectionStatus.connecting:
      case ConnectionStatus.disconnecting:
        break;
    }
  }

  /// An attempt of the walk past its switch, or the one with no walk.
  bool get _attempting =>
      _timesAlone || state.phase == FallbackPhase.trying && !_switching;

  void _onSample(TunnelStatistics sample) {
    if (!_attempting) return;
    if (sample.ownSentBytes > 0) _asked = true;
    _selectorsAnswer = sample.selectorReceivedBytes > 0;
    if (!_answers(sample)) return _offerSkip();
    if (_answered) return;
    _answered = true;
    _skipOffer?.cancel();
    if (state.skippable) state = state.copyWith();
    if (_window?.isActive ?? false) {
      _rise = _onOneNetwork(ref.read(riseClockProvider)() - _raisedAt);
    }
    _hold();
  }

  Future<Duration?> _onOneNetwork(Duration rise) async {
    final (before, now) = await (_raisedOn, freshNetworkFingerprint(ref)).wait;
    return before == now ? rise : null;
  }

  Future<void> _recordRise() async {
    final rise = await _rise;
    if (rise == null || !ref.mounted) return;
    await ref.read(handshakeThresholdControllerProvider.notifier).record(rise);
  }

  /// Not under a tunnel that is up with nothing sent: it is not silent.
  void _offerSkip() {
    final offer = _skipOffer;
    if (offer == null || offer.isActive) return;
    if (_answered || state.skippable || !_attempting || !state.hasNext) return;
    if (!_asked &&
        ref.read(connectionStateControllerProvider) ==
            ConnectionStatus.connected) {
      return;
    }
    state = state.copyWith(skippable: true);
  }

  void _judge() {
    if (state.phase != FallbackPhase.trying || _answered) return;
    if (_offline) {
      _waitForNetwork();
      return;
    }
    if (!_asked) {
      _hold();
      return;
    }
    final variant = state.current;
    if (_selectorsAnswer && variant != null) {
      unawaited(_judgeBesideSelectors(variant, _attempt));
      return;
    }
    _fail(_silence);
  }

  Future<void> _judgeBesideSelectors(
    ConnectionVariant variant,
    int attempt,
  ) async {
    final silent = await ownServerSilent(ref);
    if (!ref.mounted || !_stillOn(variant, attempt) || _answered) return;
    silent ? _fail(_silence) : _hold();
  }

  VariantFailure get _silence =>
      _hasHandshake ? VariantFailure.noHandshake : VariantFailure.noAnswer;

  bool _answers(TunnelStatistics sample) => farEndAnswered(
    sample,
    chained: ref.read(sessionChainProvider) != null,
    window: _threshold,
  );

  bool get _hasHandshake {
    final variant = state.current;
    if (variant == null) return false;
    final container = ref
        .read(serversControllerProvider)
        .value
        ?.servers
        .where((server) => server.id == variant.serverId)
        .firstOrNull
        ?.tunnelContainerNamed(variant.containerName);
    return switch (container?.container?.protocol) {
      VpnProtocol.awg || VpnProtocol.wireGuard => true,
      _ => false,
    };
  }

  /// Held for as long as it took to come up, or two half-working ways in would
  /// take turns forever.
  void _hold() {
    _window?.cancel();
    _window = null;
    _settle?.cancel();
    _settle = Timer(_threshold, _settled);
  }

  /// An XRay way in over TCP is asked past the freeze threshold before it
  /// counts: its handshake and short pages pass a filter that freezes the
  /// bytes after them.
  void _settled() {
    if (_timesAlone) {
      _cancelTimers();
      unawaited(_recordRise());
      return;
    }
    if (!_answered &&
        ref.read(connectionStateControllerProvider) !=
            ConnectionStatus.connected) {
      return _offline ? _waitForNetwork() : _fail(_silence);
    }
    final variant = state.current;
    final documents = variant == null ? const <String>[] : _freezeDocuments;
    if (variant == null || documents.isEmpty) return _keep();
    _cancelTimers();
    unawaited(_checkFreeze(variant, documents, _attempt));
  }

  /// One per branch the session's balancer may take. Empty when any of them is
  /// not TCP, as a filter cannot freeze it.
  List<String> get _freezeDocuments {
    final running = ref.read(runningTunnelConfigProvider);
    if (running == null) return const [];
    final documents = sessionProbeDocuments(running);
    return documents.every(xrayCarriesTcp) ? documents : const [];
  }

  /// Only every branch frozen drops the way in: the session may be on any
  /// other, and one that could not be asked says nothing of the bytes.
  Future<void> _checkFreeze(
    ConnectionVariant variant,
    List<String> documents,
    int attempt,
  ) async {
    final List<FreezeVerdict> verdicts;
    try {
      verdicts = await ref
          .read(tunnelChannelProvider)
          .checkXrayFreeze(
            documents,
            host: ref.read(freezeProbeHostControllerProvider).host,
            timeout: _freezeTimeout,
            aroundTunnel: true,
          );
    } on Object catch (error) {
      _logger.warning('The freeze check could not ask: $error');
      if (_stillOn(variant, attempt)) _keep();
      return;
    }
    if (!_stillOn(variant, attempt)) return;
    final frozen = verdicts
        .where((verdict) => verdict == FreezeVerdict.frozen)
        .length;
    if (frozen > 0 && frozen == verdicts.length) {
      _logger.info('The way in froze past the first kilobytes');
      _fail(VariantFailure.frozen);
      return;
    }
    if (frozen > 0) {
      _logger.info(
        '$frozen of ${verdicts.length} branches froze past the first '
        'kilobytes; the way in is kept for the rest',
      );
    }
    _keep();
  }

  bool _stillOn(ConnectionVariant variant, int attempt) =>
      attempt == _attempt &&
      state.phase == FallbackPhase.trying &&
      state.current == variant &&
      !_switching;

  void _keep() {
    final current = state.current;
    final variant = current?.onOwnSet;
    _rounds = 0;
    _held = true;
    _byPerson = false;
    _settledOn = variant;
    _cancelTimers();
    if (current != null && current.secondSet) {
      unawaited(_takeSecondSet(current));
    }
    if (variant != null) {
      unawaited(_recordRise());
      unawaited(
        _learn(variant, _networkSinceRaise(), {
          for (final MapEntry(:key, :value) in _failedOn.entries)
            if (key != current && key != variant) key: value,
        }),
      );
    }
    if (state.isFallingBack) {
      _logger.info(
        'Connected on way in ${state.position} of ${state.total}, '
        'after ${state.tried.length} that did not work',
      );
    }
    state = FallbackState.idle;
  }

  /// The network the current attempt has stood on since it was raised, null
  /// where that moved or cannot be read.
  Future<NetworkFingerprint?> _networkSinceRaise() async {
    final (before, now) = await (_raisedOn, freshNetworkFingerprint(ref)).wait;
    return before == now ? now : null;
  }

  /// Only a way in that [failed] on the very network [variant] holds on is to
  /// blame, and [variant] is preferred on no other.
  Future<void> _learn(
    ConnectionVariant variant,
    Future<NetworkFingerprint?> held,
    Map<ConnectionVariant, Future<NetworkFingerprint?>> failed,
  ) async {
    final network = await held;
    final blamed = <ConnectionVariant>[
      for (final MapEntry(:key, :value) in failed.entries)
        if (await value == network) key,
    ];
    if (!ref.mounted) return;
    await ref
        .read(lastGoodVariantControllerProvider.notifier)
        .remember(variant, network: network);
    if (!ref.mounted) return;
    await ref
        .read(variantStrikesControllerProvider.notifier)
        .strike(network, variants: blamed);
  }

  /// The set that answered becomes the container's own, and the one it carried
  /// the way back, should its server go back.
  Future<void> _takeSecondSet(ConnectionVariant variant) async {
    final server = ref
        .read(serversControllerProvider)
        .value
        ?.servers
        .withId(variant.serverId);
    final container = server?.tunnelContainerNamed(variant.containerName);
    final switched = container == null ? null : switchedObfuscation(container);
    if (server == null || switched == null) return;
    _logger.info('The second obfuscation set answered; it is carried now');
    final saved = await ref
        .read(serversControllerProvider.notifier)
        .replace(server.withContainer(switched));
    if (saved case Failure(:final failure)) {
      _logger.warning('The second obfuscation set was not kept: $failure');
      return;
    }
    // The record turned round, so the session is on the chosen way again.
    final running = ref.read(runningTunnelConfigProvider);
    if (running?[ConfigKeys.sessionVariant] == variant.encode()) {
      ref.read(runningTunnelConfigProvider.notifier).started({
        ...?running,
        ConfigKeys.sessionVariant: variant.onOwnSet.encode(),
      });
    }
  }

  void _fail(VariantFailure failure) {
    final variant = state.current;
    if (variant == null) return;
    _cancelTimers();
    _failedOn[variant] = _networkSinceRaise();

    final tried = TriedVariant(variant, failure);
    if (!state.hasNext) {
      state = state.copyWith(
        phase: FallbackPhase.exhausted,
        tried: [...state.tried, tried],
      );
      _logger.warning(
        'None of the ${state.total} ways in worked; '
        'the last one ended in ${failure.name}',
      );
      // A network gone dead fails every way in too, so the held session is walked again.
      if (_held && ref.read(reconnectControllerProvider)) {
        _walkAgainAfterFailure();
        return;
      }
      if (_refetchable() case final groupId?) {
        unawaited(_refetch(groupId));
        return;
      }
      unawaited(ref.read(connectionStateControllerProvider.notifier).abandon());
      return;
    }

    _moveOn(tried);
    _after(_delayAfter(state.tried.length), _raiseCurrent);
  }

  void _moveOn(TriedVariant tried) => state = state.copyWith(
    phase: FallbackPhase.waiting,
    attempt: state.attempt + 1,
    tried: [...state.tried, tried],
  );

  /// [step] once [delay] has passed, unless the tunnel was stopped from
  /// elsewhere meanwhile: a failed tunnel does not change its status for that.
  void _after(Duration delay, Future<void> Function() step) {
    final asked = ref.read(stopAskedControllerProvider);
    final stops = _stops;
    final attempt = ref.read(walkAttemptControllerProvider.notifier)
      // A person's own walk still shows as connecting between two ways in.
      ..report(_byPerson ? null : delay);
    _delay = Timer(delay, () {
      attempt.report(null);
      if (_stoppedSince(stops, _stops) ||
          (!asked && ref.read(stopAskedControllerProvider))) {
        stop();
        return;
      }
      unawaited(step());
    });
  }

  bool get _walksAgain =>
      _held &&
      _refetching == null &&
      ref.read(connectionFallbackEnabledControllerProvider) &&
      ref.read(reconnectControllerProvider) &&
      !ref.read(obfuscationTuningActiveProvider) &&
      ref.read(pausedUntilControllerProvider) == null &&
      !ref.read(trustedNetworkHoldControllerProvider) &&
      !ref.read(portalHoldControllerProvider);

  /// Only after a failure of a session that had held: a plain disconnect is
  /// somebody stopping the tunnel. Without a limit, as the service raises its
  /// own session again for as long as it takes.
  void _walkAgainAfterFailure() {
    if (!_walksAgain) return;

    _rounds++;
    _cancelTimers();
    _logger.info('The session failed on its own; walking the ways in again');
    _after(_delayAfter(_rounds), () async {
      if (_walksAgain) await _walk(again: true);
    });
  }

  /// The active server's subscription, unless it was asked too recently.
  String? _refetchable() {
    if (!ref.read(connectionFallbackEnabledControllerProvider)) return null;
    final servers = ref.read(serversControllerProvider).value;
    final active = servers?.activeServer;
    if (servers == null || active == null) return null;
    return switch (servers.catalog.groupOf(active.id)) {
      ServerGroup(:final id, subscription: _?)
          when !_refetched.containsKey(id) =>
        id,
      _ => null,
    };
  }

  /// Asked once the tunnel is down, over the network a strict mode lifts on
  /// running out. Only servers added or moved are worth another walk.
  Future<void> _refetch(String groupId) async {
    final generation = _generation;
    _refetching = groupId;
    _refetched[groupId] = Timer(
      _refetchSpacing,
      () => _refetched.remove(groupId),
    );
    state = state.copyWith(refetch: SubscriptionRefetch.asking);
    final before = _nodesOf(groupId);
    _logger.info('Asking the subscription again after the walk ran out');
    await ref.read(connectionStateControllerProvider.notifier).abandon();
    if (generation != _generation) return;
    final refreshed = await ref
        .read(subscriptionsControllerProvider.notifier)
        .refreshJoining(groupId);
    if (generation != _generation) return;
    _refetching = null;
    if (state.phase != FallbackPhase.exhausted) return;
    if (refreshed
        case Success(value: SubscriptionChanges(:final added, :final changed))
        when added + changed > 0) {
      _logger.info('The subscription brought $added new and $changed moved');
      await _walk(
        again: true,
        renewed: {
          for (final MapEntry(:key, :value) in _nodesOf(groupId).entries)
            if (before[key]?.identity != value.identity) key,
        },
      );
      return;
    }
    state = state.copyWith(
      refetch: refreshed is Failure
          ? SubscriptionRefetch.failed
          : SubscriptionRefetch.nothingNew,
    );
    _walkAgainAfterFailure();
  }

  /// By server id, what the provider last sent.
  Map<String, SubscriptionNode> _nodesOf(String groupId) =>
      ref
          .read(serversControllerProvider)
          .value
          ?.catalog
          .groupWithId(groupId)
          ?.subscription
          ?.arrival
          .nodes ??
      const {};

  Duration _delayAfter(int failures) {
    var delay = _firstDelay;
    for (var step = 1; step < failures; step++) {
      delay *= 2;
      if (delay >= _longestDelay) return _longestDelay;
    }
    return delay;
  }

  void _waitForNetwork() {
    _cancelTimers();
    state = state.copyWith(phase: FallbackPhase.offline);
    _loweredForNetwork = switch (ref.read(connectionStateControllerProvider)) {
      ConnectionStatus.disconnected || ConnectionStatus.disconnecting => false,
      _ => true,
    };
    unawaited(
      ref
          .read(connectionStateControllerProvider.notifier)
          .disconnect(interim: true),
    );
    _delay = Timer(networkPoll, _recheckNetwork);
  }

  void _recheckNetwork() {
    if (state.phase != FallbackPhase.offline) return;
    if (!_offline) {
      unawaited(_raiseOnReturn());
      return;
    }
    unawaited(ref.read(connectionStateControllerProvider.notifier).askStatus());
    _delay = Timer(networkPoll, _recheckNetwork);
  }

  Future<void> _raiseOnReturn() async {
    final generation = _generation;
    final network = await freshNetworkFingerprint(ref);
    if (!ref.mounted ||
        generation != _generation ||
        state.phase != FallbackPhase.offline) {
      return;
    }
    _reorderFor(network);
    await _raiseCurrent();
  }

  /// The ways in still to come, in the order of another [network]. One that
  /// failed before stays behind: the walk is one round.
  void _reorderFor(NetworkFingerprint? network) {
    final order = _orderFor;
    if (order == null || network == null || network == _orderedFor) return;
    _orderedFor = network;
    final ahead = state.variants.skip(state.attempt).toSet();
    state = state.copyWith(
      variants: [
        ...state.variants.take(state.attempt),
        for (final variant in order(network))
          if (ahead.contains(variant)) variant,
      ],
    );
  }

  Future<void> _raiseCurrent() async {
    final variant = state.current;
    if (variant == null) return;
    if (_offline) {
      _waitForNetwork();
      return;
    }
    final attempt = ++_attempt;
    final generation = _generation;
    _loweredForNetwork = false;
    _switching = true;
    state = state.copyWith(phase: FallbackPhase.trying);
    await ref
        .read(connectionStateControllerProvider.notifier)
        .raise(
          variant,
          spare: _spareBeside(variant),
          terms: _terms,
          passed: _passedBefore(variant),
        );
    if (attempt != _attempt ||
        generation != _generation ||
        state.phase != FallbackPhase.trying) {
      return;
    }

    // Timed from here: taking the previous tunnel down can take seconds.
    _markRaised();
    _answered = false;
    _asked = false;
    _selectorsAnswer = false;
    _switching = false;

    // A refusal during the switch was ignored above and still counts.
    final status = ref.read(connectionStateControllerProvider);
    if (_refusedHere(status)) {
      stop();
      return;
    }
    if (status == ConnectionStatus.failed) {
      _fail(VariantFailure.refused);
      return;
    }
    _armWindow();
  }

  /// The containers of the same server left before [variant] on this network,
  /// so a rule naming one does not take the session back. Null without such a
  /// rule.
  Future<Map<String, Object?>?>? _passedBefore(ConnectionVariant variant) {
    final rules = ref.read(networkServersControllerProvider).value ?? const [];
    final named = {
      for (final rule in rules)
        if (rule.serverId == variant.serverId) ?rule.container,
    };
    final left =
        {
          ..._failedOn.keys,
          for (final tried in state.tried) tried.variant,
        }.where(
          (way) =>
              way.serverId == variant.serverId &&
              way.containerName != variant.containerName &&
              named.contains(way.containerName),
        );
    return left.isEmpty ? null : _passedHere(left.toList());
  }

  Future<Map<String, Object?>?> _passedHere(
    List<ConnectionVariant> left,
  ) async {
    final failedOn = {..._failedOn};
    final here = await freshNetworkFingerprint(ref);
    if (here == null) return null;
    final containers = <String>{
      for (final way in left)
        // One skipped by hand never failed, and was left on this network.
        if (!failedOn.containsKey(way) || await failedOn[way] == here)
          way.containerName,
    };
    return containers.isEmpty ? null : encodePassedWays(here, containers);
  }

  /// The next way into the server of [current], one that has not failed in this
  /// walk first. With the fallback off only another entry of the same chain is
  /// the person's own choice.
  ConnectionVariant? _spareBeside(ConnectionVariant current) {
    if (!_byPerson || !ref.read(reconnectControllerProvider)) return null;
    final fallback = ref.read(connectionFallbackEnabledControllerProvider);
    final tried = {for (final tried in state.tried) tried.variant};
    final others = [
      for (final variant in [
        ...state.variants.skip(state.attempt + 1),
        ...state.variants.take(state.attempt),
      ])
        if (variant.serverId == current.serverId &&
            (fallback || variant.viaSpareEntry))
          variant,
    ];
    return others.where((variant) => !tried.contains(variant)).firstOrNull ??
        others.firstOrNull;
  }

  /// Every other way in would meet the same refusal of this device's settings.
  bool _refusedHere(ConnectionStatus status) =>
      status == ConnectionStatus.failed &&
      refusesProxySettings(ref.read(tunnelFailureControllerProvider));

  /// Not while the service holds the start for a network: no way in has been
  /// tried yet.
  void _armWindow() {
    _window?.cancel();
    _skipOffer?.cancel();
    final waits =
        ref.read(connectingStageControllerProvider) ==
        ConnectingStage.waitingForNetwork;
    _window = waits
        ? null
        : Timer(_threshold, _timesAlone ? _cancelTimers : _judge);
    _skipOffer = waits || _timesAlone
        ? null
        : Timer(_skipOfferedAfter, _offerSkip);
  }

  /// Timed again from the network's arrival, which is when the raise began.
  void _onStage(ConnectingStage? previous, ConnectingStage next) {
    if (!_attempting) return;
    if (next == ConnectingStage.waitingForNetwork) {
      _armWindow();
    } else if (previous == ConnectingStage.waitingForNetwork) {
      _markRaised();
      _armWindow();
    }
  }

  void _markRaised() {
    _raisedAt = ref.read(riseClockProvider)();
    _raisedOn = freshNetworkFingerprint(ref);
    _rise = null;
  }

  void _cancelTimers() {
    _dropTimers();
    _stopTimingAlone();
    ref.read(walkAttemptControllerProvider.notifier).report(null);
  }

  void _dropTimers() {
    _window?.cancel();
    _window = null;
    _delay?.cancel();
    _delay = null;
    _settle?.cancel();
    _settle = null;
    _skipOffer?.cancel();
    _skipOffer = null;
  }
}
