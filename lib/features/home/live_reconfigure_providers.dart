import 'dart:async';

import 'package:meta/meta.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../data/config/config_keys.dart';
import '../../data/config/json_read.dart';
import '../../data/traffic/rule_translation.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/connection/connection_variant.dart';
import '../../domain/connection/live_answer.dart';
import '../../domain/server/server.dart';
import '../servers/provider_geo_tables_providers.dart';
import '../networks/trusted_networks_providers.dart';
import '../servers/servers_providers.dart';
import '../traffic/traffic_providers.dart';
import 'connection_providers.dart';

part 'live_reconfigure_providers.g.dart';

const AppLogger _logger = AppLogger('connection');

/// What became of a config offered ahead of its settings being stored.
sealed class LiveOffer {
  const LiveOffer();
}

/// No session up on the chosen server to ask, or one that already carries it:
/// store as usual.
final class OfferUnasked extends LiveOffer {
  const OfferUnasked();
}

/// Taken, and stored while no other config could reach the session.
final class _OfferTaken extends LiveOffer {
  const _OfferTaken();
}

/// Refused, and nothing stored.
final class OfferRefused extends LiveOffer {
  const OfferRefused(this.waitsFor);

  final LiveWait? waitsFor;
}

/// A config the connected session refused, and why it waits for a reconnect.
@immutable
final class LiveRefusal {
  const LiveRefusal(this.digest, this.waitsFor);

  final String? digest;
  final LiveWait? waitsFor;

  @override
  bool operator ==(Object other) =>
      other is LiveRefusal &&
      other.digest == digest &&
      other.waitsFor == waitsFor;

  @override
  int get hashCode => Object.hash(digest, waitsFor);
}

/// How long a series of edits settles before the session is handed the
/// result. Zero outside a real run, so that no test waits out a timer.
@Riverpod(keepAlive: true)
Duration reconfigureSettle(Ref ref) => Duration.zero;

/// The digest of an edit the connected session does not carry yet. Another
/// server or protocol is not an edit. A tunnel held down by trusted networks
/// names no config, so every edit is sent to it.
@Riverpod(keepAlive: true)
String? unsentConfigDigest(Ref ref) {
  // Built on the stand-ins of settings still being read, it is no edit.
  if (!ref.watch(sessionSettingsReadProvider)) return null;
  final status = ref.watch(connectionStateControllerProvider);
  if (status == ConnectionStatus.disconnected &&
      ref.watch(trustedNetworkHoldControllerProvider) &&
      !ref.watch(networkRulesInServiceProvider)) {
    return switch (ref.watch(activeTunnelConfigProvider)) {
      Success(:final value) => readString(
        value,
        ConfigKeys.sessionConfigDigest,
      ),
      _ => null,
    };
  }
  if (!ref.watch(tunnelConfigDriftProvider) ||
      status != ConnectionStatus.connected ||
      !ref.watch(sessionOnActiveServerProvider)) {
    return null;
  }
  return switch (ref.watch(activeTunnelConfigProvider)) {
    Success(:final value) => readString(value, ConfigKeys.sessionConfigDigest),
    _ => null,
  };
}

/// Where the session up leads, each part null where nobody names it.
typedef SessionWay = ({
  String? serverId,
  String? container,
  ConnectionVariant? variant,
});

/// What this window raised, unless the platform's digest says the session has
/// moved since: then, and for a session raised elsewhere, the platform's word.
@Riverpod(keepAlive: true)
SessionWay sessionWay(Ref ref) {
  final running = ref.watch(runningTunnelConfigProvider);
  final session = ref.watch(runningSessionControllerProvider);
  final digest = ref.watch(runningConfigDigestControllerProvider);
  if (running != null &&
      (session == null ||
          digest == null ||
          running[ConfigKeys.sessionConfigDigest] == digest)) {
    return (
      serverId: readString(running, ConfigKeys.sessionServerId),
      container: readString(running, ConfigKeys.sessionContainer),
      variant: ConnectionVariant.decode(
        readString(running, ConfigKeys.sessionVariant),
      ),
    );
  }
  return (
    serverId: session?.serverId,
    container: session?.container,
    variant: ConnectionVariant.decode(session?.variant),
  );
}

/// Whether the session up runs the chosen server by its chosen way in.
@Riverpod(keepAlive: true)
bool sessionOnActiveServer(Ref ref) {
  final active = ref.watch(activeServerProvider);
  final way = ref.watch(sessionWayProvider);
  if (way.serverId != null && way.serverId != active?.id) return false;
  if (way.variant case final variant?) {
    return active != null && isChosenWay(variant, active);
  }
  return way.container == null ||
      way.container == active?.defaultContainer?.containerName;
}

/// The base a network's rule moved the connected session from, and the digest
/// of its config as built now: an edit of the base alone leaves the session's
/// own digest as it was.
@Riverpod(keepAlive: true)
({String serverId, String digest})? sessionNetworkBase(Ref ref) {
  if (ref.watch(connectionStateControllerProvider) !=
          ConnectionStatus.connected ||
      !ref.watch(sessionOnActiveServerProvider)) {
    return null;
  }
  final session = ref.watch(runningSessionControllerProvider);
  final base = session?.baseServerId;
  final container = session?.baseContainer;
  final active = ref.watch(activeServerProvider);
  if (base == null) return null;
  if (active != null && active.id == base && active.entersBy(container)) {
    return null;
  }
  return switch (ref.watch(
    networkBaseConfigProvider(base, container: container),
  )) {
    Success(:final value) => switch (readString(
      value,
      ConfigKeys.sessionConfigDigest,
    )) {
      final String digest => (serverId: base, digest: digest),
      null => null,
    },
    _ => null,
  };
}

/// Hands a changed config to the live session, which takes what it can while
/// up. The state is a config the session refused: that one waits for a
/// reconnect, and the notice says so and why.
@Riverpod(keepAlive: true)
class LiveReconfigure extends _$LiveReconfigure {
  Timer? _settling;
  bool _sending = false;
  bool _again = false;

  /// Completed when the send under way ends, for an offer waiting its turn.
  Completer<void>? _sent;

  /// Set from an offer until it is stored: the stored settings still build
  /// the config the session just left, and sending it would undo the offer.
  Completer<void>? _holding;

  /// The last offer the session refused: stored afterwards for the next
  /// connection, it is not sent to be refused again.
  LiveRefusal? _refusedOffer;

  /// The session holds an older copy of its network base than the window builds.
  bool _baseStale = false;

  /// For the next send. [_answering] is for the one under way.
  final List<Completer<bool?>> _waiting = [];
  final List<Completer<bool?>> _answering = [];
  String? _sendingDigest;

  @override
  LiveRefusal? build() {
    ref.listen<bool>(tunnelConfigDriftProvider, (_, drifted) {
      if (drifted) return;
      state = null;
      _refusedOffer = null;
    });
    ref.listen(sessionNetworkBaseProvider, (previous, next) {
      if (previous == null ||
          next == null ||
          previous.serverId != next.serverId ||
          previous.digest == next.digest) {
        return;
      }
      _baseStale = true;
      _schedule();
    });
    ref.listen<String?>(unsentConfigDigestProvider, (_, digest) {
      if (digest != null) return _schedule();
      if (!_sending) _answer(_waiting, null);
    });
    ref.onDispose(() {
      _settling?.cancel();
      _answer(_waiting, null);
      _answer(_answering, null);
    });
    return null;
  }

  /// Whether the connected session takes the edit it has not been sent yet.
  /// Null when nothing waits for it.
  Future<bool?> nextAnswer() {
    final digest = ref.read(unsentConfigDigestProvider);
    if (digest == null ||
        ref.read(connectionStateControllerProvider) !=
            ConnectionStatus.connected) {
      return Future.value();
    }
    final answer = Completer<bool?>();
    (_sending && _sendingDigest == digest ? _answering : _waiting).add(answer);
    return answer.future;
  }

  static void _answer(List<Completer<bool?>> waiting, bool? taken) {
    for (final answer in waiting) {
      answer.complete(taken);
    }
    waiting.clear();
  }

  void _schedule() {
    if (ref.read(unsentConfigDigestProvider) == null && !_baseStale) return;
    _settling?.cancel();
    final settle = ref.read(reconfigureSettleProvider);
    if (settle == Duration.zero) {
      unawaited(_send());
    } else {
      _settling = Timer(settle, () => unawaited(_send()));
    }
  }

  /// Hands [config], built from unstored settings, to the connected session
  /// and runs [store] once it has taken it. Nothing else is sent in between.
  Future<LiveOffer> offer(
    Map<String, Object?> config, {
    required Future<void> Function() store,
  }) async {
    for (var busy = _sent ?? _holding; busy != null; busy = _sent ?? _holding) {
      await busy.future;
    }
    if (!ref.mounted ||
        ref.read(connectionStateControllerProvider) !=
            ConnectionStatus.connected ||
        !ref.read(sessionOnActiveServerProvider)) {
      return const OfferUnasked();
    }
    final running = ref.read(runningTunnelConfigProvider);
    final digest = readString(config, ConfigKeys.sessionConfigDigest);
    if (digest != null &&
        digest ==
            (ref.read(runningConfigDigestControllerProvider) ??
                running?[ConfigKeys.sessionConfigDigest])) {
      return const OfferUnasked();
    }
    final offered = _withFreshBase(config);
    _refusedOffer = null;
    _sending = true;
    final holding = _holding = Completer<void>();
    try {
      final answer = await _reconfigure(
        offered,
        taken: (answer) {
          if (running != null &&
              openFlowsKeepTheirWay(running, offered, answer)) {
            ref.read(rulesTakenLiveProvider.notifier).took(digest);
          }
          ref.read(runningTunnelConfigProvider.notifier).started(offered);
        },
      );
      if (answer == null) return const OfferUnasked();
      if (!answer.applied) {
        _logger.info('The session kept its config over a draft');
        _refusedOffer = LiveRefusal(digest, answer.waitsFor);
        return OfferRefused(answer.waitsFor);
      }
      _logger.info('The session took a draft while up');
      await store();
      return const _OfferTaken();
    } finally {
      _holding = null;
      holding.complete();
      if (ref.mounted) _sendAgainIfAsked();
    }
  }

  Future<void> _send() async {
    if (_sending || _holding != null) {
      _again = true;
      return;
    }
    final edit = ref.read(unsentConfigDigestProvider) != null;
    if (!edit && !_baseStale) return;
    // Whatever goes now carries the base as the window builds it.
    _baseStale = false;
    if (!edit) return _sendBase();
    final config = switch (ref.read(activeTunnelConfigProvider)) {
      Success(:final value) => _withFreshBase(value),
      _ => null,
    };
    if (config == null) return;
    final digest = readString(config, ConfigKeys.sessionConfigDigest);
    if (_refusedOffer case final refused? when refused.digest == digest) {
      if (digest != null) {
        state = refused;
        return _sendAgainIfAsked();
      }
    }
    final held =
        ref.read(connectionStateControllerProvider) !=
        ConnectionStatus.connected;
    _sending = true;
    _sendingDigest = readString(config, ConfigKeys.sessionConfigDigest);
    _answering.addAll(_waiting);
    _waiting.clear();
    final answer = await _reconfigure(
      config,
      taken: (answer) {
        if (held) return;
        final running = ref.read(runningTunnelConfigProvider);
        if (running != null && openFlowsKeepTheirWay(running, config, answer)) {
          ref
              .read(rulesTakenLiveProvider.notifier)
              .took(readString(config, ConfigKeys.sessionConfigDigest));
        }
        ref.read(runningTunnelConfigProvider.notifier).started(config);
      },
    );
    final taken = answer?.applied ?? false;
    _answer(_answering, held || answer == null ? null : taken);
    if (!ref.mounted) return;
    if (answer == null) {
      _logger.info('The session moved before an edit of it was sent');
    } else if (held) {
      _logger.info(
        taken
            ? 'The tunnel held down took the new config'
            : 'The tunnel held down kept its config',
      );
    } else if (taken) {
      _logger.info('The session took the new config while up');
      state = null;
    } else {
      state = LiveRefusal(
        readString(config, ConfigKeys.sessionConfigDigest),
        answer.waitsFor,
      );
    }
    _sendAgainIfAsked();
  }

  /// The session's own config again, to refresh its base. The answer changes
  /// neither the config nor the notices.
  Future<void> _sendBase() async {
    if (ref.read(sessionNetworkBaseProvider) == null) return;
    final config = switch (ref.read(activeTunnelConfigProvider)) {
      Success(:final value) => value,
      _ => null,
    };
    if (config == null) return;
    final withBase = _withFreshBase(config);
    if (identical(withBase, config)) return;
    _sending = true;
    final taken = (await _reconfigure(withBase))?.applied ?? false;
    if (!ref.mounted) return;
    _logger.info(
      taken
          ? 'The session took its network base afresh'
          : 'The session kept its network base',
    );
    _sendAgainIfAsked();
  }

  /// Null where the session moved while its files were handed over. [taken]
  /// runs before anything else reaches the session.
  Future<LiveAnswer?> _reconfigure(
    Map<String, Object?> config, {
    void Function(LiveAnswer answer)? taken,
  }) async {
    final over = ref.read(connectionStateControllerProvider);
    final sent = _sent = Completer<void>();
    try {
      await ref
          .read(providerGeoTablesControllerProvider.notifier)
          .handOver(config);
      if (!ref.mounted) return null;
      return await ref
          .read(connectionStateControllerProvider.notifier)
          .reconfigure(config, over: over, taken: taken);
    } on AppFailure catch (failure) {
      _logger.failure('The session kept its config', failure);
      return LiveAnswer.unknown;
    } finally {
      _sending = false;
      _sent = null;
      sent.complete();
    }
  }

  void _sendAgainIfAsked() {
    if (!_again) return;
    _again = false;
    _schedule();
  }

  /// Without a fresh base the session returns to the settings it was moved
  /// away with.
  Map<String, Object?> _withFreshBase(Map<String, Object?> config) {
    final session = ref.read(runningSessionControllerProvider);
    final base = session?.baseServerId;
    final container = session?.baseContainer;
    if (base == null ||
        base == config[ConfigKeys.sessionServerId] &&
            (container == null ||
                container == config[ConfigKeys.sessionContainer])) {
      return config;
    }
    switch (ref.read(networkBaseConfigProvider(base, container: container))) {
      case Success(:final value):
        return {
          ...config,
          ConfigKeys.networkBase: <String, Object?>{
            ConfigKeys.sessionServerId: base,
            'config': value,
          },
        };
      case Failure(:final failure):
        _logger.failure('The base of the network rules was not built', failure);
      case null:
        _logger.warning('The base of the network rules is no longer listed');
    }
    return config;
  }
}

/// The server a network's rule moved the session from, by the [container] it
/// was entered by. Null once the server is gone.
@Riverpod(keepAlive: true)
Result<Map<String, Object?>>? networkBaseConfig(
  Ref ref,
  String serverId, {
  String? container,
}) {
  final servers = ref.watch(serversControllerProvider).value?.servers;
  final server = servers?.withId(serverId);
  if (server == null) return null;
  final chosen = server.defaultContainer?.containerName;
  final left = container == null
      ? null
      : server.tunnelContainerNamed(container);
  final byChoice =
      left == null ||
      !left.isConnectable ||
      left.containerName == chosen ||
      ref.watch(protocolsChosenAwayProvider)[serverId] == chosen;
  return tunnelConfigOf(
    ref,
    server,
    containerName: byChoice ? null : left.containerName,
  );
}

/// The protocols a person chose for servers the session was not on. The base
/// of the network rules follows such a choice, and not one the window made
/// after a rule.
@Riverpod(keepAlive: true)
class ProtocolsChosenAway extends _$ProtocolsChosenAway {
  @override
  Map<String, String> build() => const {};

  void chose(String serverId, String containerName) =>
      state = {...state, serverId: containerName};
}

/// The digest of a config a live session took with other traffic rules, for
/// the notice that flows already open keep the way they were given.
@Riverpod(keepAlive: true)
class RulesTakenLive extends _$RulesTakenLive {
  @override
  String? build() => null;

  void took(String? digest) => state = digest;
}

enum SessionNotice { refused, openFlowsKeepTheirWay }

/// The notices said while a screen listens to a series of edits. Leaving the
/// screen ends the series.
@riverpod
class SessionNoticesSaid extends _$SessionNoticesSaid {
  @override
  Set<SessionNotice> build() => const {};

  /// Records [notice], false when this series said it already.
  bool first(SessionNotice notice) {
    if (state.contains(notice)) return false;
    state = {...state, notice};
    return true;
  }
}

/// A session that took new traffic rules in place judges a flow when it opens
/// and leaves open flows on their way.
bool openFlowsKeepTheirWay(
  Map<String, Object?> running,
  Map<String, Object?> next,
  LiveAnswer answer,
) {
  if (!answer.applied || answer.flowsDropped) return false;
  bool differs(String key) => '${running[key]}' != '${next[key]}';
  return const [
    SplitTunnelKeys.domainRules,
    SplitTunnelKeys.defaultDirection,
    SplitTunnelKeys.sites,
  ].any(differs);
}
