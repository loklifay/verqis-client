import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/connection/dual_path_mode.dart';
import '../../domain/connection/failure_layers.dart';
import '../../domain/connection/live_answer.dart';
import '../../domain/server/port_range.dart';
import '../../domain/server/traffic_cover.dart';
import '../../domain/traffic/dns_transport.dart';
import '../../domain/traffic/resolver_check.dart';
import '../../domain/traffic/resolver_comparison.dart';
import '../../domain/traffic/route_explanation.dart';
import '../config/json_read.dart';
import '../diagnostics/platform_diagnostics.dart';
import '../platform/channel_missing.dart';
import '../platform/pigeon/tunnel.g.dart';
import '../traffic/resolver_check_codec.dart';
import '../traffic/resolver_comparison_codec.dart';
import '../traffic/route_explanation_codec.dart';
import 'platform_logs.dart';
import 'probe_result.dart';
import 'server_reach_codec.dart';
import 'tunnel_channel.dart';
import 'tunnel_status_codec.dart';
import 'xray_probe_answers.dart';
import 'xray_rejection.dart';
import '../../domain/settings/port_holder.dart';
import '../../domain/settings/proxy_profile.dart';
import '../settings/proxy_codec.dart';

const AppLogger _logger = AppLogger('tunnel');

const String _channelPrefix = 'io.verqis.client/tunnel';

const Duration _validationDeadline = Duration(seconds: 15);

/// The documents one call to the probes carries at most, in UTF-16 units: a
/// call is one Binder transaction, and up to [xrayProbeCallsAtOnce] of them
/// share the process's buffer in flight.
const int _xrayCallChars = 32000;

/// Past this a document is not sent at all, even alone in its call.
const int _xrayDocumentChars = 128000;

final class AndroidTunnelChannel implements TunnelChannel {
  AndroidTunnelChannel({
    TunnelHostApi? api,
    EventChannel? statusEvents,
    EventChannel? statisticsEvents,
  }) : _api = api ?? TunnelHostApi(),
       _statusEvents =
           statusEvents ?? const EventChannel('$_channelPrefix/state'),
       _statisticsEvents =
           statisticsEvents ?? const EventChannel('$_channelPrefix/stats');

  final TunnelHostApi _api;
  final EventChannel _statusEvents;
  final EventChannel _statisticsEvents;

  Stream<TunnelStatus>? _status;
  Stream<TunnelStatistics>? _statistics;

  /// The numbers [TunnelHostApi.cancelXrayProbe] names a batch by.
  int _xrayBatches = 0;

  @override
  Future<void> start(Map<String, Object?> config) =>
      _call('start', () => _api.start(jsonEncode(config)));

  /// [openNetwork] is not sent, as for [pause].
  @override
  Future<void> stop({
    bool openNetwork = false,
    bool switching = false,
    bool interim = false,
  }) => _call('stop', () => _api.stop(switching));

  /// Android's kill switch is a system setting, so [openNetwork] means nothing
  /// here.
  @override
  Future<void> pause(DateTime until, {required bool openNetwork}) =>
      _call('pause', () => _api.pause(until.millisecondsSinceEpoch));

  @override
  Future<void> resumeNow() => _call('resumeNow', _api.resumeNow);

  @override
  Future<void> setPortHopping(PortHoppingPlan? plan) => _call(
    'setPortHopping',
    () => _api.setPortHopping(_portHoppingCallOf(plan)),
  );

  @override
  Future<void> setTrafficCover(TrafficCover? cover, List<String> targets) =>
      _call(
        'setTrafficCover',
        () => _api.setTrafficCover(_trafficCoverCallOf(cover, targets)),
      );

  @override
  Future<void> forgetAutoBypass() =>
      _call('forgetAutoBypass', _api.forgetAutoBypass);

  @override
  Future<void> forgetAutoBypassName(String name) =>
      _call('forgetAutoBypassName', () => _api.forgetAutoBypassName(name));

  @override
  Future<void> retrySecondChannel() =>
      _call('retrySecondChannel', _api.retrySecondChannel);

  @override
  Future<RouteExplanation?> explainRoute(
    String name,
    List<String> addresses, {
    String? app,
  }) async => parseRouteExplanation(
    await _call('explainRoute', () => _api.explainRoute(name, addresses, app)),
  );

  @override
  Future<bool?> probeResolver(String address, {bool datagram = false}) =>
      _call('probeResolver', () => _api.probeResolver(address, datagram));

  @override
  Future<ResolverCheck?> checkResolver(
    String address,
    DnsTransport transport, {
    Future<void>? until,
  }) async => parseResolverCheck(
    await _call(
      'checkResolver',
      () => _api.checkResolver(address, transport.name),
    ),
  );

  @override
  Future<List<ProxyAddress>> shareAddresses() async => [
    for (final network in await _call(
      'shareAddresses',
      () => _api.shareAddresses(),
    ))
      proxyAddressOf(network.address, network.transport),
  ];

  @override
  Future<bool> admitProxyGuest(ProxyInvitation invitation) => _call(
    'admitProxyGuest',
    () => _api.admitProxyGuest(
      ProxyGuestCall(
        id: invitation.id,
        user: invitation.user,
        password: invitation.password,
        lifetimeMillis: invitation.term.lifetime?.inMilliseconds ?? 0,
        localNetwork: invitation.localNetwork,
      ),
    ),
  );

  @override
  Future<bool> revokeProxyGuest(String id) =>
      _call('revokeProxyGuest', () => _api.revokeProxyGuest(id));

  /// Android has hidden other apps' sockets since version 10.
  @override
  Future<PortHolder?> portHolder(int port) async => null;

  @override
  Future<List<String>?> recentNames() =>
      _call('recentNames', () => _api.recentNames());

  @override
  Future<ResolverComparison?> compareResolvers(
    String name,
    String tunnelResolver,
  ) async => parseResolverComparison(
    await _call(
      'compareResolvers',
      () => _api.compareResolvers(name, tunnelResolver),
    ),
  );

  @override
  Future<LiveAnswer> reconfigure(Map<String, Object?> config) async {
    final answer = await _call(
      'reconfigure',
      () => _api.reconfigure(jsonEncode(config)),
    );
    return liveAnswerOf(
      applied: answer.applied,
      flowsDropped: answer.flowsDropped,
      waitsFor: answer.waitsFor,
    );
  }

  @override
  Future<void> forgetAppsLetThrough(Map<String, DateTime> taken) => _call(
    'forgetAppsLetThrough',
    () => _api.forgetAppsLetThrough({
      for (final MapEntry(:key, :value) in taken.entries)
        key: value.millisecondsSinceEpoch,
    }),
  );

  /// In a process of its own, so a Go runtime never stays loaded in the UI
  /// process. Bounded here too, for a process that dies silently.
  @override
  Future<List<ProbeResult>> probeXray(
    List<String> documents, {
    required Duration timeout,
    bool aroundTunnel = false,
    Future<void>? until,
  }) async => xrayProbeAnswers(
    await _askXrayInParts(documents, timeout, aroundTunnel, null, until),
    documents.length,
  );

  @override
  Future<List<FreezeVerdict>> checkXrayFreeze(
    List<String> documents, {
    required String host,
    required Duration timeout,
    bool aroundTunnel = false,
  }) async => xrayFreezeVerdicts(
    await _askXrayInParts(documents, timeout, aroundTunnel, host, null),
    documents.length,
  );

  @override
  Future<ServerReach> reachServer({
    List<String> doors = const <String>[],
    String? document,
    required Duration timeout,
    bool aroundTunnel = false,
  }) async => serverReachOf(
    decodeJsonObject(
          await _call(
            'reachServer',
            () => _api
                .reachServer(
                  doors,
                  document,
                  timeout.inMilliseconds,
                  aroundTunnel,
                )
                .timeout(
                  serverReachTime(timeout, greets: document != null),
                  onTimeout: () => throw const TunnelFailure(
                    TunnelFailureReason.serviceUnavailable,
                  ),
                ),
          ),
        ) ??
        const <String, Object?>{},
    doors.length,
  );

  @override
  Future<void> holdNetworkRules() =>
      _call('holdNetworkRules', () => _api.holdNetworkRules());

  @override
  Future<void> forgetSession() => _call('forgetSession', _api.forgetSession);

  @override
  Future<void> forgetServers(Set<String> serverIds) =>
      _call('forgetServers', () => _api.forgetServers(serverIds.toList()));

  @override
  Future<void> hideServerName({required bool hidden}) =>
      _call('hideServerName', () => _api.hideServerName(hidden));

  @override
  Future<bool> setNetworkServers(List<Object?> entries) => _call(
    'setNetworkServers',
    () => _api.setNetworkServers(jsonEncode(entries)),
  );

  @override
  Future<bool> setServerCircle(List<Object?> entries) =>
      _call('setServerCircle', () => _api.setServerCircle(jsonEncode(entries)));

  @override
  Future<List<InternetAddress>> resolveServer(
    String host,
    List<String> resolvers,
  ) async => [
    for (final text in await _call(
      'resolveServer',
      () => _api.resolveServer(host, resolvers),
    ))
      ?InternetAddress.tryParse(text),
  ];

  /// One answer per document, in their order, in calls under [_xrayCallChars].
  /// A document past [_xrayDocumentChars], or of a failed call, is unaskable.
  /// The failure is thrown only when no call was answered.
  Future<List<Object?>> _askXrayInParts(
    List<String> documents,
    Duration timeout,
    bool aroundTunnel,
    String? freezeHost,
    Future<void>? until,
  ) async {
    final answers = List<Object?>.filled(documents.length, null);
    final parts = <List<int>>[];
    var part = <int>[];
    var chars = 0;
    for (var index = 0; index < documents.length; index++) {
      final length = documents[index].length;
      if (length > _xrayDocumentChars) {
        answers[index] = const <String, Object?>{'unaskable': 'size'};
        continue;
      }
      if (part.isNotEmpty && chars + length > _xrayCallChars) {
        parts.add(part);
        part = <int>[];
        chars = 0;
      }
      part.add(index);
      chars += length;
    }
    if (part.isNotEmpty) parts.add(part);
    AppFailure? refused;
    var answered = false;
    var revoked = false;
    unawaited(until?.whenComplete(() => revoked = true));
    for (final (at, asked) in parts.indexed) {
      final String? reply;
      try {
        reply = revoked
            ? null
            : await _askXray(
                asked.length == documents.length
                    ? documents
                    : [for (final index in asked) documents[index]],
                timeout,
                aroundTunnel,
                freezeHost,
                until,
              );
      } on AppFailure catch (failure) {
        refused = failure;
        final unaskable = <String, Object?>{'unaskable': '$failure'};
        // A process gone or silent would only be raised again for the rest.
        final lost = switch (failure) {
          TunnelFailure(
            reason: TunnelFailureReason.serviceUnavailable ||
                TunnelFailureReason.channelMissing,
          ) =>
            true,
          _ => false,
        };
        for (final skipped in lost ? parts.skip(at) : [asked]) {
          for (final index in skipped) {
            answers[index] = unaskable;
          }
        }
        if (lost) break;
        continue;
      }
      if (reply == null) {
        for (final index in parts.skip(at).expand((part) => part)) {
          answers[index] = const <String, Object?>{'unaskable': 'cancelled'};
        }
        break;
      }
      answered = true;
      final Object? decoded = jsonDecode(reply);
      if (decoded is! List<Object?> || decoded.length != asked.length) continue;
      for (var at = 0; at < asked.length; at++) {
        answers[asked[at]] = decoded[at];
      }
    }
    if (refused != null && !answered) throw refused;
    return answers;
  }

  /// Null once [until] has revoked it.
  Future<String?> _askXray(
    List<String> documents,
    Duration timeout,
    bool aroundTunnel,
    String? freezeHost,
    Future<void>? until,
  ) => _call('probeXray', () {
    final batch = ++_xrayBatches;
    var over = false;
    final asked = _api
        .probeXray(
          documents,
          timeout.inMilliseconds,
          documents.length,
          aroundTunnel,
          freezeHost,
          batch,
        )
        .timeout(
          xrayBatchTime(documents.length, timeout) +
              const Duration(seconds: 10),
          onTimeout: () =>
              throw const TunnelFailure(TunnelFailureReason.serviceUnavailable),
        )
        .whenComplete(() => over = true);
    if (until == null) return asked;
    return Future.any<String?>([
      asked,
      until.then((_) {
        if (!over) unawaited(_cancelXray(batch));
        return null;
      }),
    ]);
  });

  /// A platform without the cancel lets the batch run out its own time.
  Future<void> _cancelXray(int batch) async {
    try {
      await _api.cancelXrayProbe(batch);
    } on PlatformException catch (error) {
      _logger.debug('An XRay probe batch was not cancelled: ${error.code}');
    } on MissingPluginException catch (error) {
      _logger.debug('An XRay probe batch was not cancelled: $error');
    }
  }

  /// In the probes' process, for the same reason.
  @override
  Future<XrayRejection?> validateXray(String document) async {
    final answer = await _call(
      'validateXray',
      () => _api
          .validateXray(document)
          .timeout(
            _validationDeadline,
            onTimeout: () => throw const TunnelFailure(
              TunnelFailureReason.serviceUnavailable,
            ),
          ),
    );
    if (answer == null) return null;
    final Object? decoded = jsonDecode(answer);
    return decoded is Map<String, Object?>
        ? XrayRejection.fromJson(decoded)
        : null;
  }

  @override
  Future<void> setDualPath(DualPathMode mode) =>
      _call('setDualPath', () => _api.setDualPath(mode.wire));

  @override
  Future<void> requestStatus() => _call('requestStatus', _api.requestStatus);

  @override
  Stream<TunnelStatus> get status => _status ??= _statusEvents
      .receiveBroadcastStream()
      .map(parseTunnelStatus)
      .transform(_failureErrors<TunnelStatus>())
      .asBroadcastStream();

  /// Not `asBroadcastStream`: it would keep the platform subscription after the
  /// last listener, and the `cancel` that stops the service pushing would never
  /// be sent.
  @override
  Stream<TunnelStatistics> get statistics => _statistics ??= _statisticsEvents
      .receiveBroadcastStream()
      .map(parseTunnelStatistics)
      .transform(_failureErrors<TunnelStatistics>());

  @override
  Future<void> setSaveLogs({
    required bool enabled,
    required DateTime? until,
    required int sizeLimit,
  }) => _call(
    'setSaveLogs',
    () => _api.setSaveLogs(
      enabled,
      until?.millisecondsSinceEpoch ?? 0,
      sizeLimit,
    ),
  );

  @override
  bool get boundsLogSize => true;

  @override
  Future<bool> isSavingLogs() => _call('isSavingLogs', _api.isSavingLogs);

  @override
  Future<PlatformLogs> logs() async {
    final logs = await _call('getLogs', _api.getLogs);
    return PlatformLogs(
      header: logs.header,
      own: logs.own,
      ownBytes: logs.ownBytes,
      system: logs.system,
      cutOlder: logs.cutOlder,
    );
  }

  @override
  Future<void> clearLogs() => _call('clearLogs', _api.clearLogs);

  @override
  Future<void> expireLogs(DateTime until) => clearLogs();

  /// JSON rather than a map: a nested map arrives as `Map<Object?, Object?>`
  /// at every level.
  @override
  Future<PlatformDiagnostics> diagnostics() async {
    final decoded = jsonDecode(await _call('diagnostics', _api.diagnostics));
    if (decoded is! Map<String, Object?>) return PlatformDiagnostics.none;
    return parseAndroidDiagnostics(decoded);
  }

  Future<T> _call<T>(String method, Future<T> Function() call) async {
    try {
      return await call();
    } on PlatformException catch (error, stackTrace) {
      if (isChannelMissing(error)) {
        _logger.warning('Channel $method is missing', error, stackTrace);
        throw const TunnelFailure(TunnelFailureReason.channelMissing);
      }
      _logger.warning('Channel call $method failed', error, stackTrace);
      throw _failureOf(error.code);
    }
  }
}

/// Null keeps the tunnel on the port it entered by.
PortHoppingCall? _portHoppingCallOf(PortHoppingPlan? plan) => plan == null
    ? null
    : PortHoppingCall(
        from: plan.ports.from,
        to: plan.ports.to,
        minPeriodSeconds: plan.minPeriod.inSeconds,
        maxPeriodSeconds: plan.maxPeriod.inSeconds,
        settleForSeconds: plan.settleFor.inSeconds,
      );

/// Null covers nothing.
TrafficCoverCall? _trafficCoverCallOf(
  TrafficCover? cover,
  List<String> targets,
) => cover == null
    ? null
    : TrafficCoverCall(
        mode: cover.mode.wireName,
        minSize: cover.minSize,
        maxSize: cover.maxSize,
        minPeriodMillis: cover.minPeriod.inMilliseconds,
        maxPeriodMillis: cover.maxPeriod.inMilliseconds,
        quietForMillis: cover.quietFor.inMilliseconds,
        targets: targets,
      );

StreamTransformer<T, T> _failureErrors<T>() =>
    StreamTransformer<T, T>.fromHandlers(
      handleError: (error, stackTrace, sink) {
        _logger.warning('Tunnel event stream error', error, stackTrace);
        sink.addError(
          error is PlatformException
              ? _failureOf(error.code)
              : const TunnelFailure(TunnelFailureReason.startFailed),
          stackTrace,
        );
      },
    );

AppFailure _failureOf(String code) => switch (code) {
  'permission_denied' => const TunnelFailure(
    TunnelFailureReason.permissionDenied,
  ),
  'invalid_config' => const ConfigFailure(ConfigFailureReason.malformed),
  'already_running' => const TunnelFailure(
    TunnelFailureReason.permissionPending,
  ),
  'service_unavailable' => const TunnelFailure(
    TunnelFailureReason.serviceUnavailable,
  ),
  'pause_unavailable' => const TunnelFailure(
    TunnelFailureReason.pauseUnavailable,
  ),
  'handshake_timeout' => const TunnelFailure(
    TunnelFailureReason.handshakeTimeout,
  ),
  'engine_stopped' => const TunnelFailure(TunnelFailureReason.engineStopped),
  'server_unresolved' => const TunnelFailure(
    TunnelFailureReason.serverUnresolved,
  ),
  'port_unavailable' => const TunnelFailure(
    TunnelFailureReason.proxyPortUnavailable,
  ),
  'system_tunnel_unavailable' => const ConfigFailure(
    ConfigFailureReason.ikev2Unavailable,
  ),
  'ike_refused' => const TunnelFailure(TunnelFailureReason.ikeRefused),
  'ike_credentials' => const TunnelFailure(TunnelFailureReason.ikeCredentials),
  'log_not_cleared' => const StorageFailure(StorageFailureReason.deleteFailed),
  'request_too_large' => const TunnelFailure(
    TunnelFailureReason.requestTooLarge,
  ),
  _ => const TunnelFailure(TunnelFailureReason.startFailed),
};
