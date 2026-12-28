import 'dart:convert';

import 'package:flutter/services.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../domain/traffic/telegram_endpoints.dart';
import '../../domain/traffic/telegram_relay.dart';
import '../desktop/service_client.dart';
import '../desktop/service_protocol.dart';
import '../platform/channel_missing.dart';
import '../platform/pigeon/dpi_probe.g.dart';

const AppLogger _logger = AppLogger('telegram');

/// Asks every Telegram datacenter through the relay's endpoints, the way a
/// flow would leave now.
abstract interface class TelegramCheck {
  Future<Result<TelegramCheckOutcome>> check(TelegramEndpoints endpoints);
}

/// Android: the router in the application's own process, on the network under
/// any tunnel, which is the one the session's relay leaves by.
final class TelegramCheckChannel implements TelegramCheck {
  TelegramCheckChannel([DpiProbeHostApi? api])
    : _api = api ?? DpiProbeHostApi();

  final DpiProbeHostApi _api;

  @override
  Future<Result<TelegramCheckOutcome>> check(
    TelegramEndpoints endpoints,
  ) async {
    try {
      final network = await _api.pinNetwork();
      if (network == null) {
        return const Result.failure(
          DpiEngineFailure(DpiEngineFailureReason.noInterface),
        );
      }
      final answer = await _api.checkTelegram(
        network,
        jsonEncode(encodeTelegramEndpoints(endpoints)),
      );
      return Result.success(decodeTelegramCheck(jsonDecode(answer)));
    } on PlatformException catch (error, stackTrace) {
      if (isChannelMissing(error)) {
        _logger.warning('The check is not available here', error, stackTrace);
        return const Result.failure(
          PlatformFailure(PlatformFailureReason.channelMissing),
        );
      }
      _logger.warning('The check failed', error, stackTrace);
      return const Result.failure(
        PlatformFailure(PlatformFailureReason.callFailed),
      );
    }
  }
}

/// Windows and Linux: the service, on a connection of its own.
final class ServiceTelegramCheck implements TelegramCheck {
  ServiceTelegramCheck(this._client);

  final ServiceClient _client;

  /// The service gives the whole check 75 seconds.
  static const Duration _deadline = Duration(seconds: 100);

  @override
  Future<Result<TelegramCheckOutcome>> check(
    TelegramEndpoints endpoints,
  ) async {
    try {
      final answer = await _client.callAside(
        ServiceProtocol.methodTelegramCheck,
        encodeTelegramEndpoints(endpoints),
        deadline: _deadline,
      );
      return Result.success(decodeTelegramCheck(answer));
    } on AppFailure catch (failure) {
      _logger.failure('The check failed', failure);
      return Result.failure(failure);
    }
  }
}

Map<String, Object?> encodeTelegramEndpoints(TelegramEndpoints endpoints) =>
    <String, Object?>{
      'fronting': endpoints.fronting,
      'workers': endpoints.workers,
      'community': endpoints.community,
    };

/// The router answers the list alone, the service wraps it with `held`.
TelegramCheckOutcome decodeTelegramCheck(Object? document) {
  final held = document is Map<String, Object?> && document['held'] == true;
  final list = document is Map<String, Object?>
      ? document['datacenters']
      : document;
  return TelegramCheckOutcome([
    if (list is List<Object?>)
      for (final entry in list) ?_reach(entry),
  ], held: held);
}

TelegramReach? _reach(Object? entry) {
  if (entry is! Map<String, Object?>) return null;
  final datacenter = entry['dc'];
  if (datacenter is! int) return null;
  final endpoint = entry['endpoint'];
  final kind = TelegramEndpointKind.values.asNameMap()[entry['kind']];
  if (endpoint is String && endpoint.isNotEmpty && kind != null) {
    final millis = entry['millis'];
    return TelegramReach.reached(
      datacenter: datacenter,
      endpoint: endpoint,
      kind: kind,
      elapsed: Duration(milliseconds: millis is int ? millis : 0),
    );
  }
  return TelegramReach.failed(
    datacenter: datacenter,
    failure:
        TelegramReachFailure.values.asNameMap()[entry['failure']] ??
        TelegramReachFailure.unreached,
  );
}

/// What `telegram.relay.status` and `telegram.relay.set` answer.
TelegramRelayStatus decodeTelegramRelayStatus(Object? document) {
  if (document is! Map<String, Object?>) return TelegramRelayStatus.off;
  final state =
      TelegramRelayState.values.asNameMap()[document['state']] ??
      TelegramRelayState.off;
  final port = document['port'];
  return TelegramRelayStatus(
    state,
    port: port is int ? port : null,
    held: document['held'] == true,
  );
}
