import 'dart:async';
import 'dart:io';

import '../../core/errors.dart';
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
import '../../core/ids.dart';
import '../config/json_read.dart';
import '../desktop/service_client.dart';
import '../diagnostics/platform_diagnostics.dart';
import '../desktop/service_protocol.dart';
import '../traffic/resolver_check_codec.dart';
import '../traffic/resolver_comparison_codec.dart';
import '../traffic/route_explanation_codec.dart';
import 'platform_logs.dart';
import 'probe_result.dart';
import 'server_reach_codec.dart';
import 'tunnel_call_codec.dart';
import 'tunnel_channel.dart';
import 'tunnel_status_codec.dart';
import 'xray_probe_answers.dart';
import 'xray_rejection.dart';
import '../../domain/settings/port_holder.dart';
import '../../domain/settings/proxy_profile.dart';
import '../settings/proxy_codec.dart';

final class DesktopTunnelChannel implements TunnelChannel {
  DesktopTunnelChannel(this._client) {
    _notifications = _client.notifications.listen(_onNotification);
    _services = _client.statuses.listen(_onServiceStatus);
  }

  final ServiceClient _client;

  // Not `late`: that would subscribe on first read, which is in [dispose].
  StreamSubscription<ServiceNotification>? _notifications;
  StreamSubscription<ServiceStatus>? _services;

  final StreamController<TunnelStatus> _status =
      StreamController<TunnelStatus>.broadcast();

  /// Samples are asked for only while someone listens: they come every second.
  late final StreamController<TunnelStatistics> _statistics =
      StreamController<TunnelStatistics>.broadcast(
        onListen: () => unawaited(_client.wantStatistics(wanted: true)),
        onCancel: () => unawaited(_client.wantStatistics(wanted: false)),
      );

  ConnectionStatus _last = ConnectionStatus.disconnected;

  /// Moves with everything the service pushes about the state, which comes on
  /// another connection than the answer to [requestStatus].
  int _pushed = 0;

  /// Whether a start is in flight on a service that was ready when it was sent.
  bool _startingOnService = false;

  /// Stops sent so far: a stop goes ahead of the queue, so a start still
  /// waiting in it when one went is not sent at all.
  int _stops = 0;

  /// Starts and stops in the order this window sent them, which the service
  /// keeps across the two connections: a start already on its way when a stop
  /// overtook it is not made there either.
  final String _orderClient = newLocalId(8);
  int _order = 0;

  Map<String, Object?> _nextOrder() => <String, Object?>{
    'client': _orderClient,
    'seq': ++_order,
  };

  /// A service lost mid-start is [TunnelFailureReason.engineStopped], not an
  /// unreached one.
  @override
  Future<void> start(Map<String, Object?> config) async {
    _startingOnService = _client.status == ServiceStatus.ready;
    final stops = _stops;
    try {
      await _client.call(ServiceProtocol.methodStart, <String, Object?>{
        'config': config,
        'order': _nextOrder(),
      }, () => _stops != stops);
    } on TunnelFailure catch (failure) {
      if (_startingOnService &&
          failure.reason == TunnelFailureReason.serviceUnavailable) {
        throw const TunnelFailure(TunnelFailureReason.engineStopped);
      }
      rethrow;
    } finally {
      _startingOnService = false;
    }
  }

  /// Aside: the queue may hold a start resolving its servers for seconds, and
  /// only a stop that arrives moves the service's intent. On the service it
  /// waits out the start it overtook, so it has the start's deadline.
  @override
  Future<void> stop({
    bool openNetwork = false,
    bool switching = false,
    bool interim = false,
  }) {
    _stops++;
    return _client.callAside(ServiceProtocol.methodStop, <String, Object?>{
      if (openNetwork) 'openNetwork': true,
      if (switching) 'switching': true,
      if (interim) 'interim': true,
      'order': _nextOrder(),
    }, deadline: const Duration(seconds: 60));
  }

  @override
  Future<void> pause(DateTime until, {required bool openNetwork}) =>
      _client.call(ServiceProtocol.methodPause, <String, Object?>{
        'untilMillis': until.millisecondsSinceEpoch,
        'openNetwork': openNetwork,
      });

  @override
  Future<void> resumeNow() => _client.call(ServiceProtocol.methodPauseResume);

  @override
  Future<void> setPortHopping(PortHoppingPlan? plan) => _client.call(
    ServiceProtocol.methodPortHopping,
    encodePortHoppingCall(plan),
  );

  @override
  Future<void> setTrafficCover(TrafficCover? cover, List<String> targets) =>
      _client.call(
        ServiceProtocol.methodTrafficCover,
        encodeTrafficCoverCall(cover, targets),
      );

  /// The auto-bypass list exists only in Android's serverless session.
  @override
  Future<void> forgetAutoBypass() async {}

  @override
  Future<void> forgetAutoBypassName(String name) async {}

  /// The second channel exists only on Android.
  @override
  Future<void> retrySecondChannel() async {}

  @override
  Future<RouteExplanation?> explainRoute(
    String name,
    List<String> addresses, {
    String? app,
  }) async => routeExplanationOf(
    await _client.call(ServiceProtocol.methodExplainRoute, <String, Object?>{
      'name': name,
      'addresses': addresses,
      'program': ?app,
    }),
  );

  /// Aside: a session laying new routes answers in seconds, not at once.
  @override
  Future<LiveAnswer> reconfigure(Map<String, Object?> config) async {
    final answer = await _client.callAside(
      ServiceProtocol.methodReconfigure,
      <String, Object?>{'config': config},
      deadline: const Duration(seconds: 30),
    );
    return liveAnswerOf(
      applied: readBool(answer, 'applied') ?? false,
      flowsDropped: readBool(answer, 'flowsDropped') ?? false,
      waitsFor: readString(answer, 'waitsFor'),
    );
  }

  /// The service lets no program through by itself.
  @override
  Future<void> forgetAppsLetThrough(Map<String, DateTime> taken) async {}

  @override
  Future<void> hideServerName({required bool hidden}) async {}

  /// Aside: the question waits seconds for a resolver that may not be there.
  @override
  Future<bool?> probeResolver(String address, {bool datagram = false}) async =>
      readBool(
        await _client.callAside(
          ServiceProtocol.methodProbeResolver,
          <String, Object?>{'address': address, 'datagram': datagram},
          deadline: const Duration(seconds: 10),
        ),
        'answered',
      );

  /// Aside, as [probeResolver], for both questions of the check. A service
  /// before this method cannot ask.
  @override
  Future<ResolverCheck?> checkResolver(
    String address,
    DnsTransport transport, {
    Future<void>? until,
  }) async {
    try {
      final answer = await _client.callAside(
        ServiceProtocol.methodCheckResolver,
        <String, Object?>{'address': address, 'transport': transport.name},
        deadline: const Duration(seconds: 16),
        until: until,
      );
      return resolverCheckOf(readObject(answer, 'verdict'));
    } on TunnelFailure catch (failure) {
      if (failure.reason != TunnelFailureReason.serviceOutdated) rethrow;
      return null;
    }
  }

  /// The service routes by addresses and keeps no names to offer.
  @override
  Future<List<ProxyAddress>> shareAddresses() async => decodeProxyAddresses(
    (await _client.call(ServiceProtocol.methodProxyAddresses))['addresses'],
  );

  @override
  Future<bool> admitProxyGuest(ProxyInvitation invitation) async =>
      readBool(
        await _client.call(
          ServiceProtocol.methodProxyGuestAdmit,
          <String, Object?>{
            'id': invitation.id,
            'user': invitation.user,
            'password': invitation.password,
            'seconds': invitation.term.lifetime?.inSeconds ?? 0,
            'localNetwork': invitation.localNetwork,
          },
        ),
        'taken',
      ) ??
      false;

  @override
  Future<bool> revokeProxyGuest(String id) async =>
      readBool(
        await _client.call(
          ServiceProtocol.methodProxyGuestRevoke,
          <String, Object?>{'id': id},
        ),
        'taken',
      ) ??
      false;

  @override
  Future<PortHolder?> portHolder(int port) async {
    final answer = await _client.call(
      ServiceProtocol.methodPortHolder,
      <String, Object?>{'port': port},
    );
    final pid = readInt(answer, 'pid');
    if (pid == null) return null;
    return PortHolder(pid: pid, name: readString(answer, 'name') ?? '');
  }

  @override
  Future<List<String>?> recentNames() async => null;

  /// Aside, as [probeResolver]: two resolvers may each keep quiet for seconds.
  @override
  Future<ResolverComparison?> compareResolvers(
    String name,
    String tunnelResolver,
  ) async => resolverComparisonOf(
    await _client.callAside(
      ServiceProtocol.methodCompareResolvers,
      <String, Object?>{'name': name, 'resolver': tunnelResolver},
      deadline: const Duration(seconds: 10),
    ),
  );

  @override
  Future<void> holdNetworkRules() async {
    await _client.call(ServiceProtocol.methodHoldNetworkRules);
  }

  @override
  Future<void> forgetSession() async {
    await _client.call(ServiceProtocol.methodForget);
  }

  @override
  Future<void> forgetServers(Set<String> serverIds) async {
    await _client.call(ServiceProtocol.methodForgetServers, <String, Object?>{
      'serverIds': serverIds.toList(),
    });
  }

  /// The service's answer to the call is its taking them.
  @override
  Future<bool> setNetworkServers(List<Object?> entries) async {
    final answer = await _client.call(ServiceProtocol.methodSetNetworkServers, {
      'entries': entries,
    });
    return readBool(answer, 'taken') ?? false;
  }

  /// The notification that steps through the circle is Android's alone.
  @override
  Future<bool> setServerCircle(List<Object?> entries) async => false;

  @override
  Future<List<InternetAddress>> resolveServer(
    String host,
    List<String> resolvers,
  ) async {
    final answer = await _client.callAside(
      ServiceProtocol.methodResolveServer,
      <String, Object?>{'host': host, 'resolvers': resolvers},
      deadline: const Duration(seconds: 30),
    );
    return [
      for (final text in readStringList(answer, 'addresses'))
        ?InternetAddress.tryParse(text),
    ];
  }

  /// A little over the probe's timeout, so the service's own «no answer»
  /// arrives first.
  @override
  Future<List<ProbeResult>> probeXray(
    List<String> documents, {
    required Duration timeout,
    bool aroundTunnel = false,
    Future<void>? until,
  }) async {
    var revoked = false;
    unawaited(until?.whenComplete(() => revoked = true));
    final answer = await _client.callAside(
      ServiceProtocol.methodProbeXray,
      <String, Object?>{
        'documents': documents,
        'timeout': timeout.inMilliseconds,
        'atOnce': documents.length,
      },
      deadline:
          xrayBatchTime(documents.length, timeout) + const Duration(seconds: 5),
      until: until,
    );
    if (revoked && !answer.containsKey('answers')) {
      return List<ProbeResult>.filled(
        documents.length,
        const ProbeUnaskable('cancelled'),
      );
    }
    return xrayProbeAnswers(answer['answers'], documents.length);
  }

  @override
  Future<List<FreezeVerdict>> checkXrayFreeze(
    List<String> documents, {
    required String host,
    required Duration timeout,
    bool aroundTunnel = false,
  }) async {
    final answer = await _client.callAside(
      ServiceProtocol.methodProbeXray,
      <String, Object?>{
        'documents': documents,
        'timeout': timeout.inMilliseconds,
        'atOnce': documents.length,
        'freezeHost': host,
      },
      deadline:
          xrayBatchTime(documents.length, timeout) + const Duration(seconds: 5),
    );
    return xrayFreezeVerdicts(answer['answers'], documents.length);
  }

  @override
  Future<ServerReach> reachServer({
    List<String> doors = const <String>[],
    String? document,
    required Duration timeout,
    bool aroundTunnel = false,
  }) async => serverReachOf(
    await _client.callAside(
      ServiceProtocol.methodReachServer,
      <String, Object?>{
        'doors': doors,
        'document': ?document,
        'timeout': timeout.inMilliseconds,
      },
      deadline: serverReachTime(timeout, greets: document != null),
    ),
    doors.length,
  );

  @override
  Future<XrayRejection?> validateXray(String document) async {
    final answer = await _client.callAside(
      ServiceProtocol.methodValidateXray,
      <String, Object?>{'document': document},
      deadline: const Duration(seconds: 10),
    );
    return switch (answer['rejection']) {
      final Map<String, Object?> rejection => XrayRejection.fromJson(rejection),
      _ => null,
    };
  }

  /// The desktop holds no second link.
  @override
  Future<void> setDualPath(DualPathMode mode) async {}

  /// The service always keeps its own log, in a ring of fixed length.
  @override
  Future<void> setSaveLogs({
    required bool enabled,
    required DateTime? until,
    required int sizeLimit,
  }) async {}

  @override
  bool get boundsLogSize => false;

  @override
  Future<bool> isSavingLogs() async => true;

  @override
  Future<PlatformLogs> logs() async {
    final answer = await _client.call(ServiceProtocol.methodLog);
    final lines = answer['lines'];
    if (lines is! List) return PlatformLogs.none;
    return PlatformLogs(
      own: [
        for (final line in lines)
          if (line is String) line,
      ].join('\n'),
    );
  }

  /// The log ring lives in the service, shared with the tunnel process.
  @override
  Future<void> clearLogs() => _client.call(ServiceProtocol.methodLogClear);

  /// An older service knows no deadline and can only drop the whole log.
  @override
  Future<void> expireLogs(DateTime until) async {
    try {
      await _client.call(ServiceProtocol.methodLogUntil, <String, Object?>{
        'untilMillis': until.millisecondsSinceEpoch,
      });
    } on TunnelFailure catch (failure) {
      if (failure.reason != TunnelFailureReason.serviceOutdated) rethrow;
      await clearLogs();
    }
  }

  @override
  Future<PlatformDiagnostics> diagnostics() async => parseServiceDiagnostics(
    await _client.callAside(
      ServiceProtocol.methodDiagnostics,
      const <String, Object?>{},
      deadline: const Duration(seconds: 30),
    ),
  );

  /// Every change is pushed, so an answer overtaken by a push tells nothing
  /// the push or the one after it does not.
  @override
  Future<void> requestStatus() async {
    final pushed = _pushed;
    final answer = await _client.call(ServiceProtocol.methodStatus);
    if (pushed != _pushed) return;
    _report(parseTunnelStatus(answer));
  }

  @override
  Stream<TunnelStatus> get status => _status.stream;

  @override
  Stream<TunnelStatistics> get statistics => _statistics.stream;

  Future<void> dispose() async {
    await _notifications?.cancel();
    await _services?.cancel();
    await _status.close();
    await _statistics.close();
  }

  void _onNotification(ServiceNotification notification) {
    switch (notification.method) {
      case ServiceProtocol.notifyState:
        _pushed++;
        _report(parseTunnelStatus(notification.params));
      case ServiceProtocol.notifyStatistics:
        if (!_statistics.isClosed) {
          _statistics.add(parseTunnelStatistics(notification.params));
        }
      case ServiceProtocol.notifyError:
        _pushed++;
        _fail(failureSaid(notification.params));
    }
  }

  /// Only a service lost under a live or starting tunnel is reported, a missing
  /// one is already on screen.
  void _onServiceStatus(ServiceStatus status) {
    if (status == ServiceStatus.ready) return;
    _pushed++;
    if (_last == ConnectionStatus.disconnected) return;
    _fail(const TunnelFailure(TunnelFailureReason.engineStopped));
  }

  void _report(TunnelStatus status) {
    _last = status.status;
    if (!_status.isClosed) _status.add(status);
  }

  void _fail(AppFailure failure) {
    _last = ConnectionStatus.disconnected;
    if (_status.isClosed) return;
    _status.addError(failure);
  }
}
