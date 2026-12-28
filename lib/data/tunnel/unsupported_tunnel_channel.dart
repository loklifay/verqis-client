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
import '../diagnostics/platform_diagnostics.dart';
import 'probe_result.dart';
import 'xray_probe_answers.dart';
import 'platform_logs.dart';
import 'tunnel_channel.dart';
import 'xray_rejection.dart';
import '../../domain/settings/port_holder.dart';
import '../../domain/settings/proxy_profile.dart';

/// The app runs and says so on a missing channel.
final class UnsupportedTunnelChannel implements TunnelChannel {
  const UnsupportedTunnelChannel();

  @override
  Future<void> start(Map<String, Object?> config) async =>
      throw const TunnelFailure(TunnelFailureReason.channelMissing);

  @override
  Future<void> stop({
    bool openNetwork = false,
    bool switching = false,
    bool interim = false,
  }) async {}

  @override
  Future<void> pause(DateTime until, {required bool openNetwork}) async =>
      throw const TunnelFailure(TunnelFailureReason.channelMissing);

  @override
  Future<void> resumeNow() async {}

  @override
  Future<void> setPortHopping(PortHoppingPlan? plan) async {}

  @override
  Future<void> setTrafficCover(
    TrafficCover? cover,
    List<String> targets,
  ) async {}

  @override
  Future<void> forgetAutoBypass() async {}

  @override
  Future<void> forgetAutoBypassName(String name) async {}

  @override
  Future<void> retrySecondChannel() async {}

  @override
  Future<RouteExplanation?> explainRoute(
    String name,
    List<String> addresses, {
    String? app,
  }) async => null;

  @override
  Future<bool?> probeResolver(String address, {bool datagram = false}) async =>
      null;

  @override
  Future<ResolverCheck?> checkResolver(
    String address,
    DnsTransport transport, {
    Future<void>? until,
  }) async => null;

  @override
  Future<List<ProxyAddress>> shareAddresses() async => const [];

  @override
  Future<bool> admitProxyGuest(ProxyInvitation invitation) async => false;

  @override
  Future<bool> revokeProxyGuest(String id) async => false;

  @override
  Future<PortHolder?> portHolder(int port) async => null;

  @override
  Future<List<String>?> recentNames() async => null;

  @override
  Future<ResolverComparison?> compareResolvers(
    String name,
    String tunnelResolver,
  ) async => null;

  @override
  Future<LiveAnswer> reconfigure(Map<String, Object?> config) async =>
      const LiveAnswer(applied: false, waitsFor: LiveWait.engine);

  @override
  Future<void> forgetAppsLetThrough(Map<String, DateTime> taken) async {}

  @override
  Future<void> holdNetworkRules() async {}

  @override
  Future<void> forgetSession() async {}

  @override
  Future<void> forgetServers(Set<String> serverIds) async {}

  @override
  Future<void> hideServerName({required bool hidden}) async {}

  @override
  Future<bool> setNetworkServers(List<Object?> entries) async => false;

  @override
  Future<bool> setServerCircle(List<Object?> entries) async => false;

  @override
  Future<List<InternetAddress>> resolveServer(
    String host,
    List<String> resolvers,
  ) async => throw const TunnelFailure(TunnelFailureReason.channelMissing);

  @override
  Future<List<ProbeResult>> probeXray(
    List<String> documents, {
    required Duration timeout,
    bool aroundTunnel = false,
    Future<void>? until,
  }) async => throw const TunnelFailure(TunnelFailureReason.channelMissing);

  @override
  Future<List<FreezeVerdict>> checkXrayFreeze(
    List<String> documents, {
    required String host,
    required Duration timeout,
    bool aroundTunnel = false,
  }) async => throw const TunnelFailure(TunnelFailureReason.channelMissing);

  @override
  Future<ServerReach> reachServer({
    List<String> doors = const <String>[],
    String? document,
    required Duration timeout,
    bool aroundTunnel = false,
  }) async => throw const TunnelFailure(TunnelFailureReason.channelMissing);

  @override
  Future<XrayRejection?> validateXray(String document) async =>
      throw const TunnelFailure(TunnelFailureReason.channelMissing);

  @override
  Future<void> setDualPath(DualPathMode mode) async {}

  @override
  Future<void> requestStatus() async {}

  @override
  Stream<TunnelStatus> get status => const Stream<TunnelStatus>.empty();

  @override
  Stream<TunnelStatistics> get statistics =>
      const Stream<TunnelStatistics>.empty();

  @override
  Future<void> setSaveLogs({
    required bool enabled,
    required DateTime? until,
    required int sizeLimit,
  }) async {}

  @override
  bool get boundsLogSize => false;

  @override
  Future<bool> isSavingLogs() async => false;

  @override
  Future<PlatformLogs> logs() async => PlatformLogs.none;

  @override
  Future<void> clearLogs() async {}

  @override
  Future<void> expireLogs(DateTime until) async {}

  @override
  Future<PlatformDiagnostics> diagnostics() async => PlatformDiagnostics.none;
}
