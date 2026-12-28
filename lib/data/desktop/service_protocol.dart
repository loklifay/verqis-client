import 'dart:convert';

import '../../core/errors.dart';
import '../config/json_read.dart';

/// Mirrors the service's `internal/rpc/protocol.go`, both change together.
abstract final class ServiceProtocol {
  /// Must equal the service's `rpc.ProtocolVersion`. Which side is ahead only
  /// words the banner.
  static const int version = 1;

  /// The service's `rpc.maxMessageSize`, in UTF-8 bytes with the line end: a
  /// longer request line ends the connection that carried it.
  static const int maxMessageBytes = 8 << 20;

  /// The service's `rpc.MaxUploadBytes`: the largest table one upload carries.
  static const int maxUploadBytes = 64 << 20;

  static const String methodVersion = 'version';
  static const String methodSubscribe = 'subscribe';
  static const String methodSubscriptionStatistics = 'subscription.statistics';
  static const String methodStart = 'tunnel.start';
  static const String methodStop = 'tunnel.stop';
  static const String methodStatus = 'tunnel.status';
  static const String methodLog = 'service.log';
  static const String methodLogClear = 'service.log.clear';
  static const String methodLogUntil = 'service.log.until';
  static const String methodForget = 'service.forget';
  static const String methodDiagnostics = 'service.diagnostics';
  static const String methodReload = 'client.reload';
  static const String methodKillSwitch = 'killswitch.set';
  static const String methodKillSwitchTrial = 'killswitch.trial';
  static const String methodKillSwitchTrialStop = 'killswitch.trial.stop';
  static const String methodInvisibility = 'invisibility.set';
  static const String methodLocalPorts = 'invisibility.ports';
  static const String methodPause = 'tunnel.pause';
  static const String methodPauseResume = 'tunnel.pause.resume';
  static const String methodPortHopping = 'tunnel.hopping.set';
  static const String methodTrafficCover = 'tunnel.cover.set';
  static const String methodNetworkRules = 'networks.set';
  static const String methodSplitTunnelStatus = 'splittunnel.status';
  static const String methodSplitTunnelInstall = 'splittunnel.install';
  static const String methodSplitTunnelUninstall = 'splittunnel.uninstall';
  static const String methodSplitTunnelTake = 'splittunnel.take';
  static const String methodSplitTunnelReturn = 'splittunnel.return';
  static const String methodSplitTunnelPrograms = 'splittunnel.programs';
  static const String methodAppTraffic = 'traffic.apps';

  static const String methodGeoStatus = 'geo.status';
  static const String methodGeoInstall = 'geo.install';
  static const String methodGeoRemove = 'geo.remove';
  static const String methodGeoUploadBegin = 'geo.upload.begin';
  static const String methodGeoUploadChunk = 'geo.upload.chunk';
  static const String methodGeoUploadCommit = 'geo.upload.commit';
  static const String methodGeoExtraStatus = 'geo.extra.status';
  static const String methodGeoExtraInstall = 'geo.extra.install';
  static const String methodGeoExtraRetain = 'geo.extra.retain';

  static const String methodRuleListsStatus = 'rules.lists.status';
  static const String methodRuleListsInstall = 'rules.lists.install';
  static const String methodRuleListsRetain = 'rules.lists.retain';

  static const String methodExplainRoute = 'route.explain';
  static const String methodProbeResolver = 'resolver.probe';
  static const String methodCheckResolver = 'resolver.check';
  static const String methodPortHolder = 'port.holder';
  static const String methodCompareResolvers = 'resolver.compare';
  static const String methodReconfigure = 'tunnel.reconfigure';
  static const String methodProbeXray = 'xray.probe';
  static const String methodResolveServer = 'server.resolve';
  static const String methodReachServer = 'server.reach';
  static const String methodHoldNetworkRules = 'network.hold';
  static const String methodForgetServers = 'tunnel.forgetServers';
  static const String methodSetNetworkServers = 'network.servers';
  static const String methodValidateXray = 'xray.validate';

  static const String methodUpdateInstall = 'update.install';

  static const String methodDpiStatus = 'dpi.status';
  static const String methodDpiInstall = 'dpi.install';
  static const String methodDpiRemove = 'dpi.remove';
  static const String methodDpiProbe = 'dpi.probe';
  static const String methodDpiProbeStop = 'dpi.probe.stop';
  static const String methodDpiProbeQuic = 'dpi.probe.quic';

  static const String methodTelegramRelay = 'telegram.relay.set';
  static const String methodTelegramRelayStatus = 'telegram.relay.status';
  static const String methodProxyAddresses = 'proxy.addresses';
  static const String methodProxyGuestAdmit = 'proxy.guest.admit';
  static const String methodProxyGuestRevoke = 'proxy.guest.revoke';
  static const String methodTelegramCheck = 'telegram.check';

  static const String notifyState = 'tunnel.state';
  static const String notifyStatistics = 'tunnel.statistics';
  static const String notifyError = 'tunnel.error';
  static const String notifyReload = 'client.reload';
  static const String notifyDpi = 'dpi.changed';
}

/// -32603 is a method that failed unnamed, i.e. a session that did not start,
/// any other JSON-RPC code means a service this build cannot talk to.
abstract final class ServiceErrorCode {
  static const int invalidConfig = 1;
  static const int alreadyRunning = 2;
  static const int adapterFailed = 3;
  static const int startFailed = 4;
  static const int splitTunnel = 5;
  static const int nothingToPause = 6;
  static const int proxyRefused = 7;
  static const int handshakeTimeout = 8;
  static const int geoTables = 9;
  static const int portUnavailable = 10;
  static const int update = 11;
  static const int dpiEngine = 12;
  static const int notOwner = 13;
  static const int appTraffic = 14;
  static const int killSwitchUnsaved = 15;
  static const int serverUnresolved = 16;
  static const int logClearUnsaved = 17;
  static const int forgetUnsaved = 18;
  static const int routingConflict = 19;
  static const int trialRefused = 20;
  static const int adapterBlocked = 21;
  static const int adapterServiceOff = 22;
  static const int internal = -32603;
}

sealed class ServiceMessage {
  const ServiceMessage();
}

final class ServiceResponse extends ServiceMessage {
  const ServiceResponse({required this.id, this.result, this.error});

  final int id;
  final Map<String, Object?>? result;
  final ServiceError? error;
}

final class ServiceNotification extends ServiceMessage {
  const ServiceNotification(this.method, this.params, {this.seq});

  final String method;
  final Map<String, Object?> params;

  /// One broadcast carries one number on every connection of the service.
  final int? seq;
}

final class ServiceError {
  const ServiceError(this.code, this.reason);

  final int code;
  final String reason;

  AppFailure get failure => switch (code) {
    ServiceErrorCode.invalidConfig => const ConfigFailure(
      ConfigFailureReason.malformed,
    ),
    ServiceErrorCode.alreadyRunning => const TunnelFailure(
      TunnelFailureReason.alreadyRunning,
    ),
    ServiceErrorCode.adapterFailed => const TunnelFailure(
      TunnelFailureReason.adapterFailed,
    ),
    ServiceErrorCode.adapterBlocked => const TunnelFailure(
      TunnelFailureReason.adapterBlocked,
    ),
    ServiceErrorCode.adapterServiceOff => const TunnelFailure(
      TunnelFailureReason.adapterServiceOff,
    ),
    ServiceErrorCode.startFailed => const TunnelFailure(
      TunnelFailureReason.startFailed,
    ),
    ServiceErrorCode.splitTunnel => TunnelFailure(
      reason == 'split_tunnel_failed'
          ? TunnelFailureReason.splitTunnelFailed
          : TunnelFailureReason.splitDriverFailed,
    ),
    ServiceErrorCode.nothingToPause => const TunnelFailure(
      TunnelFailureReason.pauseUnavailable,
    ),
    ServiceErrorCode.proxyRefused => const TunnelFailure(
      TunnelFailureReason.proxyUnderKillSwitch,
    ),
    ServiceErrorCode.handshakeTimeout => const TunnelFailure(
      TunnelFailureReason.handshakeTimeout,
    ),
    ServiceErrorCode.serverUnresolved => const TunnelFailure(
      TunnelFailureReason.serverUnresolved,
    ),
    ServiceErrorCode.geoTables => const GeoTablesFailure(
      GeoTablesFailureReason.serviceRefused,
    ),
    ServiceErrorCode.portUnavailable => const TunnelFailure(
      TunnelFailureReason.proxyPortUnavailable,
    ),
    ServiceErrorCode.routingConflict => const TunnelFailure(
      TunnelFailureReason.routingConflict,
    ),
    ServiceErrorCode.update => UpdateFailure(switch (reason) {
      'unsigned' => UpdateFailureReason.unsigned,
      'no_asset' => UpdateFailureReason.noAsset,
      'download_failed' => UpdateFailureReason.unreachable,
      'digest_mismatch' => UpdateFailureReason.digestMismatch,
      // not_newer, launch_failed, no_session, no_key, busy: the log says which.
      _ => UpdateFailureReason.installRefused,
    }),
    ServiceErrorCode.dpiEngine => DpiEngineFailure(
      dpiEngineFailureReasonOf(reason),
    ),
    ServiceErrorCode.notOwner => const TunnelFailure(
      TunnelFailureReason.permissionDenied,
    ),
    ServiceErrorCode.appTraffic => const PlatformFailure(
      PlatformFailureReason.callFailed,
    ),
    ServiceErrorCode.killSwitchUnsaved => const StorageFailure(
      StorageFailureReason.writeFailed,
    ),
    ServiceErrorCode.logClearUnsaved => const StorageFailure(
      StorageFailureReason.writeFailed,
    ),
    ServiceErrorCode.forgetUnsaved => const StorageFailure(
      StorageFailureReason.writeFailed,
    ),
    ServiceErrorCode.trialRefused => const PlatformFailure(
      PlatformFailureReason.callFailed,
    ),
    ServiceErrorCode.internal => const TunnelFailure(
      TunnelFailureReason.startFailed,
    ),
    _ => const TunnelFailure(TunnelFailureReason.serviceOutdated),
  };
}

/// What a [ServiceProtocol.notifyError] says ended the session.
AppFailure failureSaid(Map<String, Object?> params) =>
    failureOfReason(switch (params['reason']) {
      final String reason => reason,
      _ => '',
    });

/// Covers every reason of the service's `rpc.Failure`. An unknown word is a
/// session that did not start.
AppFailure failureOfReason(String reason) => switch (reason) {
  'invalid_config' => const ConfigFailure(ConfigFailureReason.malformed),
  'already_running' => const TunnelFailure(TunnelFailureReason.alreadyRunning),
  'not_owner' => const TunnelFailure(TunnelFailureReason.permissionDenied),
  'app_traffic' => const PlatformFailure(PlatformFailureReason.callFailed),
  'trial_refused' => const PlatformFailure(PlatformFailureReason.callFailed),
  'kill_switch_unsaved' => const StorageFailure(
    StorageFailureReason.writeFailed,
  ),
  'log_clear_unsaved' => const StorageFailure(StorageFailureReason.writeFailed),
  'forget_unsaved' => const StorageFailure(StorageFailureReason.writeFailed),
  'adapter_failed' => const TunnelFailure(TunnelFailureReason.adapterFailed),
  'adapter_blocked' => const TunnelFailure(TunnelFailureReason.adapterBlocked),
  'adapter_service_off' => const TunnelFailure(
    TunnelFailureReason.adapterServiceOff,
  ),
  'nothing_to_pause' => const TunnelFailure(
    TunnelFailureReason.pauseUnavailable,
  ),
  'proxy_refused' => const TunnelFailure(
    TunnelFailureReason.proxyUnderKillSwitch,
  ),
  'handshake_timeout' => const TunnelFailure(
    TunnelFailureReason.handshakeTimeout,
  ),
  'server_unresolved' => const TunnelFailure(
    TunnelFailureReason.serverUnresolved,
  ),
  'geo_tables' => const GeoTablesFailure(GeoTablesFailureReason.serviceRefused),
  'port_unavailable' => const TunnelFailure(
    TunnelFailureReason.proxyPortUnavailable,
  ),
  'routing_conflict' => const TunnelFailure(
    TunnelFailureReason.routingConflict,
  ),
  'split_tunnel_failed' => const TunnelFailure(
    TunnelFailureReason.splitTunnelFailed,
  ),
  'invalid_params' => const TunnelFailure(TunnelFailureReason.serviceOutdated),
  _ => const TunnelFailure(TunnelFailureReason.startFailed),
};

/// The service's words for the DPI bypass component. `not_elevated` reaches
/// only the helper, whose refusal the window reads from the status.
DpiEngineFailureReason dpiEngineFailureReasonOf(String word) => switch (word) {
  'unsupported' => DpiEngineFailureReason.unsupported,
  'download_failed' => DpiEngineFailureReason.unreachable,
  'digest_mismatch' => DpiEngineFailureReason.digestMismatch,
  'blocked' => DpiEngineFailureReason.blocked,
  'not_installed' => DpiEngineFailureReason.notInstalled,
  'busy' => DpiEngineFailureReason.busy,
  'no_interface' => DpiEngineFailureReason.noInterface,
  'remove_failed' => DpiEngineFailureReason.removeFailed,
  _ => DpiEngineFailureReason.unresolved,
};

enum SplitDriverReason {
  none,
  mullvad,
  original,

  /// The original's kernel service with its daemon gone.
  originalDriver,
  foreign,
  unloading,
  noAccess,

  /// Linux: no cgroup v2, or a kernel that refuses the marking program.
  unsupportedKernel,

  /// Never sent by the service: the Dart side's word for other platforms.
  unsupported;

  static SplitDriverReason parse(Object? value) => switch (value) {
    'mullvad' => SplitDriverReason.mullvad,
    'original' => SplitDriverReason.original,
    'original_driver' => SplitDriverReason.originalDriver,
    'foreign' => SplitDriverReason.foreign,
    'unloading' => SplitDriverReason.unloading,
    'no_access' => SplitDriverReason.noAccess,
    'unsupported_kernel' => SplitDriverReason.unsupportedKernel,
    _ => SplitDriverReason.none,
  };
}

/// The number `subscription.statistics` names a subscription by, null from an
/// older service.
int? subscriptionOf(Map<String, Object?> subscribed) =>
    readInt(subscribed, 'subscription');

String encodeServiceRequest(
  int id,
  String method, [
  Map<String, Object?>? params,
]) => jsonEncode(<String, Object?>{
  'jsonrpc': '2.0',
  'id': id,
  'method': method,
  'params': ?params,
});

/// Null for a line this build does not understand, which keeps the connection.
ServiceMessage? decodeServiceMessage(String line) {
  final decoded = decodeJsonObject(line);
  if (decoded == null) return null;

  final method = decoded['method'];
  if (method is String) {
    final params = decoded['params'];
    final seq = decoded['seq'];
    return ServiceNotification(
      method,
      params is Map<String, Object?> ? params : const <String, Object?>{},
      seq: seq is int ? seq : null,
    );
  }

  final id = decoded['id'];
  if (id is! int) return null;

  final error = decoded['error'];
  if (error is Map<String, Object?>) {
    return ServiceResponse(
      id: id,
      error: ServiceError(
        switch (error['code']) {
          final int code => code,
          _ => ServiceErrorCode.internal,
        },
        switch (error['data']) {
          {'reason': final String reason} => reason,
          _ => '',
        },
      ),
    );
  }

  final result = decoded['result'];
  return ServiceResponse(
    id: id,
    result: result is Map<String, Object?> ? result : const <String, Object?>{},
  );
}
