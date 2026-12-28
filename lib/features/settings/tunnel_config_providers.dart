import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/result.dart';
import '../../data/tunnel/readable_tunnel_config.dart';
import '../../domain/connection/connection_state.dart';
import '../home/connection_providers.dart';

part 'tunnel_config_providers.g.dart';

enum TunnelConfigOrigin {
  running,

  next,

  /// Raised by the service or before this start, so the settings' document is
  /// shown in place of the unknown one.
  raisedElsewhere,
}

/// `drift` is present only where the settings moved away from the live tunnel.
typedef ShownTunnelConfig = ({
  TunnelConfigOrigin origin,
  Result<ReadableText> text,
  ReadableDrift? drift,
});

/// Null with no server. The live tunnel's own document wins: the two differ
/// exactly when a setting changed without a reconnect.
@riverpod
Future<ShownTunnelConfig?> shownTunnelConfig(Ref ref) async {
  final running = ref.watch(runningTunnelConfigProvider);
  final next = ref.watch(activeTunnelConfigProvider);
  final drifted = ref.watch(tunnelConfigDriftProvider);
  final up = switch (ref.watch(connectionStateControllerProvider)) {
    ConnectionStatus.connected || ConnectionStatus.connecting => true,
    _ => false,
  };

  if (running != null) {
    if (next case Success(:final value) when drifted) {
      final drift = await readableTunnelConfigDrift(running, value);
      return (
        origin: TunnelConfigOrigin.running,
        text: Result<ReadableText>.success(drift.running),
        drift: drift,
      );
    }
    return (
      origin: TunnelConfigOrigin.running,
      text: await _written(running),
      drift: null,
    );
  }

  final origin = up
      ? TunnelConfigOrigin.raisedElsewhere
      : TunnelConfigOrigin.next;
  return switch (next) {
    null => null,
    Success(:final value) => (
      origin: origin,
      text: await _written(value),
      drift: null,
    ),
    Failure(:final failure) => (
      origin: origin,
      text: Result<ReadableText>.failure(failure),
      drift: null,
    ),
  };
}

Future<Result<ReadableText>> _written(Map<String, Object?> config) async =>
    switch (await readableTunnelConfigText(config)) {
      final ReadableText text => Result.success(text),
      null => const Result.failure(ConfigFailure(ConfigFailureReason.missing)),
    };
