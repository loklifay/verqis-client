import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';

/// Cloned without the service beside it, the check is skipped, not failed.
const String _protocolPath = '../verqis-service/internal/rpc/protocol.go';

const Set<String> _methods = <String>{
  ServiceProtocol.methodVersion,
  ServiceProtocol.methodSubscribe,
  ServiceProtocol.methodSubscriptionStatistics,
  ServiceProtocol.methodStart,
  ServiceProtocol.methodStop,
  ServiceProtocol.methodStatus,
  ServiceProtocol.methodLog,
  ServiceProtocol.methodLogClear,
  ServiceProtocol.methodLogUntil,
  ServiceProtocol.methodDiagnostics,
  ServiceProtocol.methodForget,
  ServiceProtocol.methodReload,
  ServiceProtocol.methodKillSwitch,
  ServiceProtocol.methodKillSwitchTrial,
  ServiceProtocol.methodKillSwitchTrialStop,
  ServiceProtocol.methodInvisibility,
  ServiceProtocol.methodLocalPorts,
  ServiceProtocol.methodPause,
  ServiceProtocol.methodPauseResume,
  ServiceProtocol.methodPortHopping,
  ServiceProtocol.methodTrafficCover,
  ServiceProtocol.methodNetworkRules,
  ServiceProtocol.methodSplitTunnelStatus,
  ServiceProtocol.methodSplitTunnelInstall,
  ServiceProtocol.methodSplitTunnelUninstall,
  ServiceProtocol.methodSplitTunnelTake,
  ServiceProtocol.methodSplitTunnelReturn,
  ServiceProtocol.methodSplitTunnelPrograms,
  ServiceProtocol.methodAppTraffic,
  ServiceProtocol.methodGeoStatus,
  ServiceProtocol.methodGeoInstall,
  ServiceProtocol.methodGeoRemove,
  ServiceProtocol.methodGeoUploadBegin,
  ServiceProtocol.methodGeoUploadChunk,
  ServiceProtocol.methodGeoUploadCommit,
  ServiceProtocol.methodGeoExtraStatus,
  ServiceProtocol.methodGeoExtraInstall,
  ServiceProtocol.methodGeoExtraRetain,
  ServiceProtocol.methodRuleListsStatus,
  ServiceProtocol.methodRuleListsInstall,
  ServiceProtocol.methodRuleListsRetain,
  ServiceProtocol.methodExplainRoute,
  ServiceProtocol.methodProbeResolver,
  ServiceProtocol.methodCheckResolver,
  ServiceProtocol.methodPortHolder,
  ServiceProtocol.methodCompareResolvers,
  ServiceProtocol.methodReconfigure,
  ServiceProtocol.methodProbeXray,
  ServiceProtocol.methodResolveServer,
  ServiceProtocol.methodReachServer,
  ServiceProtocol.methodHoldNetworkRules,
  ServiceProtocol.methodForgetServers,
  ServiceProtocol.methodSetNetworkServers,
  ServiceProtocol.methodValidateXray,
  ServiceProtocol.methodUpdateInstall,
  ServiceProtocol.methodDpiStatus,
  ServiceProtocol.methodDpiInstall,
  ServiceProtocol.methodDpiRemove,
  ServiceProtocol.methodDpiProbe,
  ServiceProtocol.methodDpiProbeStop,
  ServiceProtocol.methodDpiProbeQuic,
  ServiceProtocol.methodTelegramRelay,
  ServiceProtocol.methodTelegramRelayStatus,
  ServiceProtocol.methodTelegramCheck,
  ServiceProtocol.methodProxyAddresses,
  ServiceProtocol.methodProxyGuestAdmit,
  ServiceProtocol.methodProxyGuestRevoke,
};

const Set<String> _notifications = <String>{
  ServiceProtocol.notifyState,
  ServiceProtocol.notifyStatistics,
  ServiceProtocol.notifyError,
  ServiceProtocol.notifyReload,
  ServiceProtocol.notifyDpi,
};

/// Only the service's own codes, JSON-RPC's mean the same everywhere.
const Set<int> _applicationCodes = <int>{
  ServiceErrorCode.invalidConfig,
  ServiceErrorCode.alreadyRunning,
  ServiceErrorCode.adapterFailed,
  ServiceErrorCode.startFailed,
  ServiceErrorCode.splitTunnel,
  ServiceErrorCode.nothingToPause,
  ServiceErrorCode.proxyRefused,
  ServiceErrorCode.handshakeTimeout,
  ServiceErrorCode.geoTables,
  ServiceErrorCode.portUnavailable,
  ServiceErrorCode.update,
  ServiceErrorCode.dpiEngine,
  ServiceErrorCode.notOwner,
  ServiceErrorCode.appTraffic,
  ServiceErrorCode.killSwitchUnsaved,
  ServiceErrorCode.serverUnresolved,
  ServiceErrorCode.logClearUnsaved,
  ServiceErrorCode.forgetUnsaved,
  ServiceErrorCode.routingConflict,
  ServiceErrorCode.trialRefused,
  ServiceErrorCode.adapterBlocked,
  ServiceErrorCode.adapterServiceOff,
};

Set<String> _valuesOf(String source, String prefix) =>
    RegExp('\\b$prefix\\w+\\s*=\\s*"([^"]*)"')
        .allMatches(source)
        .map((RegExpMatch match) => match.group(1)!)
        .toSet();

void main() {
  final File file = File(_protocolPath);
  if (!file.existsSync()) {
    // ignore: avoid_print, the line says why the suite is one group short
    print('no service beside this repository: $_protocolPath');
    return;
  }
  final String source = file.readAsStringSync();

  group('the service contract', () {
    test('is the version both sides compare for equality', () {
      final RegExpMatch? declared = RegExp(r'\bProtocolVersion\s*=\s*(\d+)')
          .firstMatch(source);
      expect(
        declared,
        isNotNull,
        reason: 'no ProtocolVersion in $_protocolPath',
      );
      expect(int.parse(declared!.group(1)!), ServiceProtocol.version);
    });

    test('names the same methods', () {
      expect(_valuesOf(source, 'Method'), _methods);
    });

    test('names the same notifications', () {
      expect(_valuesOf(source, 'Notify'), _notifications);
    });

    test('knows every reason the service can send', () {
      final Set<String> declared = RegExp(r'&Failure\{Code\w+,\s*"(\w+)"\}')
          .allMatches(source)
          .map((RegExpMatch match) => match.group(1)!)
          .toSet();
      expect(declared, isNotEmpty, reason: 'no failures in $_protocolPath');

      const AppFailure fallback = TunnelFailure(
        TunnelFailureReason.startFailed,
      );
      for (final String word in declared) {
        if (word == 'start_failed') continue;
        expect(
          failureOfReason(word),
          isNot(fallback),
          reason: '$word is read as a session that did not start',
        );
      }
    });

    test(
      'tells a driver that failed under a session from one never usable',
      () {
        expect(
          const ServiceError(
            ServiceErrorCode.splitTunnel,
            'split_tunnel_failed',
          ).failure,
          const TunnelFailure(TunnelFailureReason.splitTunnelFailed),
        );
        expect(
          const ServiceError(ServiceErrorCode.splitTunnel, 'mullvad').failure,
          const TunnelFailure(TunnelFailureReason.splitDriverFailed),
        );
      },
    );

    test('reads why a release was not installed', () {
      expect(
        const ServiceError(ServiceErrorCode.update, 'unsigned').failure,
        const UpdateFailure(UpdateFailureReason.unsigned),
      );
      expect(
        const ServiceError(ServiceErrorCode.update, 'digest_mismatch').failure,
        const UpdateFailure(UpdateFailureReason.digestMismatch),
      );
      expect(
        const ServiceError(ServiceErrorCode.update, 'not_newer').failure,
        const UpdateFailure(UpdateFailureReason.installRefused),
      );
    });

    test('numbers the same failures', () {
      final Set<int> declared = RegExp(r'\bCode\w+\s*=\s*(-?\d+)')
          .allMatches(source)
          .map((RegExpMatch match) => int.parse(match.group(1)!))
          .where((int code) => code > 0)
          .toSet();
      expect(declared, _applicationCodes);
      final RegExpMatch? internal = RegExp(r'\bCodeInternal\s*=\s*(-?\d+)')
          .firstMatch(source);
      expect(internal, isNotNull, reason: 'no CodeInternal in $_protocolPath');
      expect(int.parse(internal!.group(1)!), ServiceErrorCode.internal);
    });

    test('reads the number of a subscription', () {
      final Map<String, Object?> written = jsonDecode(
        File('../verqis-service/internal/rpc/testdata/subscribe.json')
            .readAsStringSync(),
      ) as Map<String, Object?>;

      expect(subscriptionOf(written), 7);
      expect(subscriptionOf(const <String, Object?>{}), isNull);
    });
  });
}
