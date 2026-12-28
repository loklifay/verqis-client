import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:ui';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/version.dart';
import '../../core/logging/app_logger.dart';
import '../../data/diagnostics/diagnostics_collector.dart';
import '../../data/diagnostics/install_logs.dart';
import '../../data/diagnostics/platform_half.dart';
import '../../data/diagnostics/sealed_snapshot.dart';
import '../../data/geo/geo_providers.dart';
import '../../data/platform/host_capabilities.dart';
import '../../data/traffic/dpi_engine_status.dart';
import '../../data/traffic/dpi_presets.dart';
import '../../data/tunnel/tunnel_channel_provider.dart';
import '../../domain/diagnostics/install_run.dart';
import '../../domain/connection/dual_path_mode.dart';
import '../../domain/diagnostics/diagnostics_snapshot.dart';
import '../../domain/traffic/dpi_strategy.dart';
import '../home/connection_fallback_providers.dart';
import '../home/connection_providers.dart';
import '../home/failure_look_providers.dart';
import '../home/names_health_providers.dart';
import '../home/tunnel_silence_providers.dart';
import '../networks/trusted_networks_providers.dart';
import '../servers/servers_providers.dart';
import '../traffic/dpi_auto_providers.dart';
import '../traffic/dpi_engine_providers.dart';
import '../traffic/geo_tables_background.dart';
import '../traffic/geo_tables_providers.dart';
import '../traffic/traffic_providers.dart';
import 'network_check_providers.dart';
import 'server_speed_providers.dart';
import 'settings_profiles_providers.dart';
import 'settings_providers.dart';

part 'diagnostics_providers.g.dart';

const AppLogger _logger = AppLogger('diagnostics');

/// Collected when watched and dropped with the screen: a snapshot is a button
/// press, never background work.
@riverpod
Future<DiagnosticsSnapshot> diagnosticsSnapshot(Ref ref) async {
  final channel = ref.watch(tunnelChannelProvider);
  final onDesktop = ref.watch(onDesktopHostProvider);
  final logging = ref.watch(loggingEnabledControllerProvider);

  final native = await readPlatformHalf(channel, logging: logging);

  return buildDiagnostics(
    DiagnosticsInput(
      collectedAt: DateTime.now(),
      appVersion: appVersion,
      appAbi: '${Abi.current()}',
      system: _system(),
      locale: _locale(ref),
      platform: native.platform,
      platformAbsence: _absence(onDesktop),
      policy: ref.read(activeTrafficPolicyProvider),
      servers: ref.read(serversControllerProvider).value?.servers ?? const [],
      activeServer: ref.read(activeServerProvider),
      onDesktop: onDesktop,
      loggingEnabled: logging,
      loggingSince: ref.read(loggingSinceProvider),
      appLog: AppLogger.recent.join('\n'),
      platformLogs: native.logs,
      unexpectedFailures: AppLogger.unexpected,
      unexpectedFailureCount: AppLogger.unexpectedCount,
      requestedMtu: ref.read(activeSessionNetworkProvider).mtu,
      bypassLocalNetwork: ref.read(localNetworkControllerProvider),
      ipv6: ref.read(activeSessionNetworkProvider).ipv6,
      dualPath: ref.read(dualPathSupportedProvider)
          ? ref.read(dualPathControllerProvider)
          : DualPathMode.off,
      reconnectOnNetworkChange: ref.read(reconnectControllerProvider),
      fallback: ref.read(connectionFallbackControllerProvider),
      fallbackEnabled: ref.read(connectionFallbackEnabledControllerProvider),
      threshold: ref.read(handshakeThresholdControllerProvider),
      lastGood: ref.read(lastGoodVariantControllerProvider).anywhere,
      chainExit: ref.read(sessionChainProvider),
      tunnelSilent: ref.read(tunnelSilenceProvider),
      namesFailingEpisodes: ref.read(namesHealthProvider).episodes,
      failureLook: ref.read(failureLookControllerProvider),
      networkCheck: ref.read(networkCheckControllerProvider),
      serverSpeed: ref.read(serverSpeedControllerProvider),
      geoTables: ref.read(installedGeoTablesProvider).value,
      geoChosen: ref.read(geoCountriesProvider),
      geoCountriesInUse: ref.read(geoCodesInUseProvider).countries,
      geoCategoriesInUse: ref.read(geoCodesInUseProvider).categories,
      geoInService: await _geoInService(ref),
      geoBackground: ref.read(geoBackgroundUpdateProvider)
          ? switch (ref.read(geoTablesBackgroundProvider)) {
              (
                :final checkedAt,
                :final attemptedAt,
                :final failure,
                installedAt: _,
              ) =>
                (
                  checkedAt: checkedAt,
                  attemptedAt: attemptedAt,
                  failure: failure?.name,
                ),
            }
          : null,
      dpi: DpiDiagnostics(
        enabled: ref.read(dpiBypassEnabledControllerProvider),
        strategy: ref.read(dpiStrategyControllerProvider),
        bypassEverything: ref.read(dpiBypassEverythingControllerProvider),
        services: ref.read(dpiServicesControllerProvider),
        telegramRelay: ref.read(dpiTelegramRelayControllerProvider),
        autoLearn: ref.read(dpiAutoLearnControllerProvider),
        learnedNames: {
          for (final learned in ref.read(dpiAutoNamesControllerProvider))
            learned.name,
        }.length,
        learnedElsewhere: await _learnedElsewhere(ref),
        climb: ref.read(dpiAutoStrategyControllerProvider),
        manualNames: ref.read(dpiManualNamesControllerProvider).length,
        engine: onDesktop ? await _dpiEngine(ref) : null,
        engineArguments: ref.read(dpiEngineArgumentsControllerProvider).length,
        climbMarks: _climbMarks(
          dpiClimbOf(ref.read(dpiClimbOrderControllerProvider)),
        ),
      ),
      manualInstalls: await ref.watch(manualInstallsProvider.future),
      sample: ref.read(tunnelStatisticsControllerProvider),
    ),
  );
}

/// Marked as the session marks the climb it hands the router.
List<({String mark, DpiStrategy strategy})> _climbMarks(
  List<DpiStrategy> climb,
) {
  final marks = dpiClimbMarks(climb);
  return [
    for (final (rung, strategy) in climb.indexed)
      (mark: marks[rung], strategy: strategy),
  ];
}

/// Setup runs started by hand on Windows, null on a host whose installer
/// leaves no such logs.
@riverpod
Future<List<InstallRun>?> manualInstalls(Ref ref) async =>
    Platform.isWindows ? await readManualInstalls() : null;

/// The key an outgoing snapshot is sealed to, overridden by tests with a pair.
@riverpod
List<int> diagnosticsRecipient(Ref ref) => base64.decode(diagnosticsPublicKey);

/// Sealed for a file or a share. The screen and the copy keep the clear text.
/// The envelope before stays readable while the next is sealed, so it comes
/// with the snapshot it holds.
@riverpod
Future<({DiagnosticsSnapshot of, String envelope})> sealedDiagnostics(
  Ref ref,
) async {
  final recipient = ref.watch(diagnosticsRecipientProvider);
  final snapshot = await ref.watch(diagnosticsSnapshotProvider.future);
  return (
    of: snapshot,
    envelope: await sealDiagnostics(
      snapshot.text,
      recipientPublicKey: recipient,
    ),
  );
}

/// Null where there is no service or it would not answer.
Future<({String geoip, String geosite})?> _geoInService(Ref ref) async {
  final service = ref.read(serviceGeoTablesProvider);
  if (service == null) return null;
  try {
    return await service.held().timeout(const Duration(seconds: 2));
  } on Object catch (error, stackTrace) {
    _logger.warning('The service did not say what it holds', error, stackTrace);
    return null;
  }
}

Future<int> _learnedElsewhere(Ref ref) async {
  final here = (await freshNetworkFingerprint(ref))?.toString();
  return {
    for (final learned in ref.read(dpiAutoNamesControllerProvider))
      if (learned.learnedElsewhere(here)) learned.name,
  }.length;
}

Future<DpiEngineStatus> _dpiEngine(Ref ref) async {
  try {
    return await ref
        .read(dpiEngineControllerProvider.future)
        .timeout(const Duration(seconds: 2));
  } on Object catch (error, stackTrace) {
    _logger.warning(
      'The service did not say what it holds of the DPI bypass',
      error,
      stackTrace,
    );
    return DpiEngineStatus.unknown;
  }
}

String _absence(bool onDesktop) {
  if (hasDesktopService) return 'the service did not answer';
  if (Platform.isAndroid) return 'the tunnel service did not answer';
  if (onDesktop) return 'no service on this platform yet';
  return 'not available on this platform';
}

String _system() =>
    '${Platform.operatingSystem} ${Platform.operatingSystemVersion}';

String _locale(Ref ref) =>
    ref.read(languageControllerProvider).locale?.languageCode ??
    PlatformDispatcher.instance.locale.toLanguageTag();
