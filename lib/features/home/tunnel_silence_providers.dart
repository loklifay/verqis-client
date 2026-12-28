import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../data/config/multihop_codec.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/connection/far_end.dart';
import '../../domain/server/multihop.dart';
import '../servers/servers_providers.dart';
import 'connection_fallback_providers.dart';
import 'connection_providers.dart';

export '../../domain/connection/far_end.dart';

part 'tunnel_silence_providers.g.dart';

/// Sent bytes below which silence means nothing: the session asked for nothing.
const int _silenceSentThreshold = 8 * 1024;

@immutable
final class SilenceWatch {
  const SilenceWatch({
    this.sentAtAnchor = 0,
    this.receivedAtAnchor = 0,
    this.since = Duration.zero,
    this.silent = false,
  });

  final int sentAtAnchor;
  final int receivedAtAnchor;

  final Duration since;

  final bool silent;

  /// The watch after one more sample, [elapsed] after the previous one.
  SilenceWatch withSample(
    TunnelStatistics sample, {
    required Duration elapsed,
    required Duration window,
  }) {
    // Counters below the anchor mean the tunnel was rebuilt.
    if (sample.sentBytes < sentAtAnchor ||
        sample.receivedBytes < receivedAtAnchor) {
      return _anchoredAt(sample);
    }

    final at = since + elapsed;
    final received = sample.receivedBytes - receivedAtAnchor;
    if (received > keepaliveBudget(at)) return _anchoredAt(sample);
    if (at < window) return _at(at);

    return sample.sentBytes - sentAtAnchor >= _silenceSentThreshold
        ? _at(at, silent: true)
        : _anchoredAt(sample);
  }

  SilenceWatch _at(Duration at, {bool? silent}) => SilenceWatch(
    sentAtAnchor: sentAtAnchor,
    receivedAtAnchor: receivedAtAnchor,
    since: at,
    silent: silent ?? this.silent,
  );

  SilenceWatch _anchoredAt(TunnelStatistics sample) => SilenceWatch(
    sentAtAnchor: sample.sentBytes,
    receivedAtAnchor: sample.receivedBytes,
  );
}

/// The exit of the active server's default container, or null when unchained.
@Riverpod(keepAlive: true)
MultihopExit? sessionChain(Ref ref) {
  final container = ref.watch(activeServerProvider)?.defaultContainer;
  if (container == null) return null;
  return chainExitOf(container);
}

/// Whether a chained tunnel carries nothing back: the entry answers and the
/// handshake is fresh while the exit is gone, which nothing else can see.
@Riverpod(keepAlive: true)
class TunnelSilence extends _$TunnelSilence {
  SilenceWatch _watch = const SilenceWatch();
  DateTime? _last;

  @override
  bool build() {
    ref.listen<TunnelStatistics>(
      tunnelStatisticsControllerProvider,
      (_, next) => _onSample(next, DateTime.now()),
    );
    ref.listen(sessionChainProvider, (_, _) => _reset());
    return false;
  }

  void _onSample(TunnelStatistics sample, DateTime now) {
    if (ref.read(sessionChainProvider) == null) {
      _reset();
      return;
    }
    final last = _last;
    _last = now;
    if (last == null) {
      _watch = const SilenceWatch().withSample(
        sample,
        elapsed: Duration.zero,
        window: _window,
      );
      return;
    }
    _watch = _watch.withSample(
      sample,
      elapsed: now.difference(last),
      window: _window,
    );
    if (state != _watch.silent) state = _watch.silent;
  }

  void _reset() {
    _watch = const SilenceWatch();
    _last = null;
    if (state) state = false;
  }

  Duration get _window => ref.read(handshakeThresholdControllerProvider).value;
}

/// Catches XRay: the WireGuard family is not connected before its first
/// handshake, and chains and fallback walks have their own verdicts.
@Riverpod(keepAlive: true)
class UnansweredSession extends _$UnansweredSession {
  DateTime? _connectedAt;

  @override
  bool build() {
    ref.listen<ConnectionStatus>(
      connectionStateControllerProvider,
      (_, next) => _onStatus(next, DateTime.now()),
    );
    ref.listen<TunnelStatistics>(
      tunnelStatisticsControllerProvider,
      (_, next) => _onSample(next, DateTime.now()),
    );
    if (ref.read(connectionStateControllerProvider) ==
        ConnectionStatus.connected) {
      _connectedAt = DateTime.now();
    }
    return false;
  }

  void _onStatus(ConnectionStatus status, DateTime now) {
    if (status == ConnectionStatus.connected) {
      _connectedAt ??= now;
      return;
    }
    _connectedAt = null;
    if (state) state = false;
  }

  void _onSample(TunnelStatistics sample, DateTime now) {
    final connectedAt = _connectedAt;
    final verdict =
        connectedAt != null &&
        ref.read(sessionChainProvider) == null &&
        !ref.read(connectionFallbackControllerProvider).isRunning &&
        neverAnswered(
          sample,
          connectedFor: now.difference(connectedAt),
          window: ref.read(handshakeThresholdControllerProvider).value,
        );
    if (state != verdict) state = verdict;
  }
}
