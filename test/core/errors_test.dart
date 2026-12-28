import 'package:verqis_client/core/errors.dart';
import 'package:flutter_test/flutter_test.dart';

/// The world saying no, nothing here is a fault of this build.
const List<AppFailure> _expected = <AppFailure>[
  SshFailure(SshFailureReason.authentication),
  SshFailure(SshFailureReason.unreachable),
  SshFailure(SshFailureReason.sudoPasswordRequired),
  SshFailure(SshFailureReason.passwordExpired),
  SshFailure(SshFailureReason.newPasswordRejected, said: 'too short'),
  ServerFailure(ServerFailureReason.dockerMissing),
  ServerFailure(ServerFailureReason.portInUse),
  ServerFailure(ServerFailureReason.obfuscationRejected),
  PatchFailure(PatchFailureReason.hostHasNoIpv6),
  PatchFailure(PatchFailureReason.trafficControlMissing),
  ConfigFailure(ConfigFailureReason.malformed),
  ConfigFailure(ConfigFailureReason.passphraseWrong),
  ConfigFailure(ConfigFailureReason.geoTablesMissing),
  TunnelFailure(TunnelFailureReason.permissionDenied),
  TunnelFailure(TunnelFailureReason.splitDriverDeclined),
  TunnelFailure(TunnelFailureReason.handshakeTimeout),
  TunnelFailure(TunnelFailureReason.serverUnresolved),
  TunnelFailure(TunnelFailureReason.routingConflict),
  TunnelFailure(TunnelFailureReason.noInternet),
  TunnelFailure(TunnelFailureReason.captivePortal),
  TunnelFailure(TunnelFailureReason.requestTooLarge),
  PlatformFailure(PlatformFailureReason.channelMissing),
  FileFailure(FileFailureReason.tooLarge),
  GeoTablesFailure(GeoTablesFailureReason.unreachable),
];

/// An assumption of this build that did not hold.
const List<AppFailure> _unexpected = <AppFailure>[
  SshFailure(SshFailureReason.privateKeyClosed),
  SshFailure(SshFailureReason.commandFailed),
  ServerFailure(ServerFailureReason.dockerFailed),
  ServerFailure(ServerFailureReason.migrationRestoreFailed),
  PatchFailure(PatchFailureReason.entrypointDamaged),
  ConfigFailure(ConfigFailureReason.chainExitMissing),
  ConfigFailure(ConfigFailureReason.rulesNeedTunnel),
  TunnelFailure(TunnelFailureReason.serviceImpostor),
  TunnelFailure(TunnelFailureReason.startFailed),
  TunnelFailure(TunnelFailureReason.engineStopped),
  PlatformFailure(PlatformFailureReason.callFailed),
  StorageFailure(StorageFailureReason.unreadable),
  StorageFailure(StorageFailureReason.lost),
  StorageFailure(StorageFailureReason.writeFailed),
  GeoTablesFailure(GeoTablesFailureReason.digestMismatch),
  GeoTablesFailure(GeoTablesFailureReason.serviceRefused),
];

void main() {
  group('expected', () {
    test('holds for the answers that are the world saying no', () {
      for (final failure in _expected) {
        expect(failure.expected, isTrue, reason: '$failure');
      }
    });

    test('does not hold for what should not have happened', () {
      for (final failure in _unexpected) {
        expect(failure.expected, isFalse, reason: '$failure');
      }
    });

    test('holds for everything a person can hand over', () {
      for (final reason in ConfigFailureReason.values) {
        if (reason == ConfigFailureReason.chainExitMissing ||
            reason == ConfigFailureReason.chainEntryMissing ||
            reason == ConfigFailureReason.chainBalanced ||
            reason == ConfigFailureReason.chainSplitsXray ||
            reason == ConfigFailureReason.chainStayUnreachable ||
            reason == ConfigFailureReason.rulesNeedTunnel) {
          continue;
        }
        expect(ConfigFailure(reason).expected, isTrue, reason: reason.name);
      }
      for (final reason in FileFailureReason.values) {
        expect(FileFailure(reason).expected, isTrue, reason: reason.name);
      }
    });

    test('always holds for the WebDAV storage', () {
      for (final reason in WebDavFailureReason.values) {
        expect(WebDavFailure(reason).expected, isTrue, reason: reason.name);
      }
    });

    test('never holds for the store of this device', () {
      for (final reason in StorageFailureReason.values) {
        expect(StorageFailure(reason).expected, isFalse, reason: reason.name);
      }
    });

    test('holds for an update only where the world said no', () {
      final expected = {
        for (final reason in UpdateFailureReason.values)
          reason: UpdateFailure(reason).expected,
      };
      expect(expected[UpdateFailureReason.unreachable], isTrue);
      expect(expected[UpdateFailureReason.cancelled], isTrue);
      expect(expected[UpdateFailureReason.notPermitted], isTrue);
      expect(expected[UpdateFailureReason.unsigned], isFalse);
      expect(expected[UpdateFailureReason.digestMismatch], isFalse);
      final built = UpdateFailure(UpdateFailureReason.values.byName('refused'));
      expect(built, const UpdateFailure(UpdateFailureReason.refused));
      expect(built.hashCode, UpdateFailure(built.reason).hashCode);
    });

    test('holds for the DPI component unless its files or removal failed', () {
      final expected = {
        for (final reason in DpiEngineFailureReason.values)
          reason: DpiEngineFailure(reason).expected,
      };
      expect(expected[DpiEngineFailureReason.blocked], isTrue);
      expect(expected[DpiEngineFailureReason.declined], isTrue);
      expect(expected[DpiEngineFailureReason.unreachable], isTrue);
      expect(expected[DpiEngineFailureReason.digestMismatch], isFalse);
      expect(expected[DpiEngineFailureReason.removeFailed], isFalse);
      final built = DpiEngineFailure(
        DpiEngineFailureReason.values.byName('blocked'),
      );
      expect(built, const DpiEngineFailure(DpiEngineFailureReason.blocked));
      expect(built.hashCode, DpiEngineFailure(built.reason).hashCode);
      expect('$built', 'DpiEngineFailure.blocked');
    });
  });

  group('a refusal of the proxy settings', () {
    test('is what every other server would meet as well', () {
      for (final failure in const <AppFailure>[
        ConfigFailure(ConfigFailureReason.proxyIncomplete),
        TunnelFailure(TunnelFailureReason.proxyUnderKillSwitch),
        TunnelFailure(TunnelFailureReason.proxyPortUnavailable),
      ]) {
        expect(refusesProxySettings(failure), isTrue, reason: '$failure');
      }
    });

    test('is not a server that did not answer or an IKEv2 port', () {
      for (final failure in const <AppFailure?>[
        null,
        ConfigFailure(ConfigFailureReason.systemTunnelAsProxy),
        TunnelFailure(TunnelFailureReason.startFailed),
        TunnelFailure(TunnelFailureReason.handshakeTimeout),
      ]) {
        expect(refusesProxySettings(failure), isFalse, reason: '$failure');
      }
    });
  });
}
