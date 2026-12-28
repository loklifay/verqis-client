// Real Amnezia Gateway, AMNEZIA_PREMIUM_KEY from the environment or ../.env.
// LIVE_GATEWAY_ISSUE=1 also issues and revokes configs, LIVE_GATEWAY_COUNTRY:
//   LIVE_GATEWAY=1 flutter test --dart-define-from-file=../verqis-gateway.json test_live/gateway_live_test.dart

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/ids.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/premium/gateway_identity.dart';
import 'package:verqis_client/data/premium/gateway_transport.dart';
import 'package:verqis_client/data/premium/premium_gateway.dart';
import 'package:verqis_client/domain/server/premium_account.dart';

import 'live_support.dart';

bool get _asked =>
    Platform.environment['LIVE_GATEWAY'] == '1' &&
    GatewayIdentity.built != null;

bool get _issueAsked =>
    Platform.environment['LIVE_GATEWAY_ISSUE'] == '1' &&
    GatewayIdentity.built != null;

void main() {
  final key = liveSetting('AMNEZIA_PREMIUM_KEY');
  final gateway = PremiumGateway(
    IoGatewayTransport(identity: GatewayIdentity.built),
  );
  final installation = newUuid();

  Future<PremiumAccount> account() async =>
      switch (await gateway.account(key, installation)) {
        Success(:final value) => value,
        Failure(:final failure) => fail('the account was not read: $failure'),
      };

  String devices(PremiumAccount read) =>
      '${read.activeDevices} of ${read.maxDevices}: '
      '${[for (final device in read.devices) '${device.os}/${device.code}${device.installation == installation ? ' (this run)' : ''}'].join(' ')}';

  test(
    'the account is read under the app\'s own name',
    () async {
      final read = await account();

      stdout
        ..writeln('plan: ${read.plan}, renewable: ${read.renewable}')
        ..writeln('ends: ${read.endsAt?.toUtc().toIso8601String()}')
        ..writeln('devices ${devices(read)}')
        ..writeln(
          'countries ${read.countries.length}: '
          '${[for (final country in read.countries) '${country.code}/${country.flag} (${country.name}, ${country.protocols.join('+')})'].join(' ')}',
        )
        ..writeln('support: ${!read.support.isEmpty}');
      expect(read.countries, isNotEmpty);
    },
    skip: !_asked || key.isEmpty
        ? 'LIVE_GATEWAY=1, AMNEZIA_PREMIUM_KEY and the gateway identity'
        : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'this device is issued AmneziaWG, then VLESS, and revoked',
    () async {
      final before = await account();
      stdout.writeln('devices before: ${devices(before)}');
      final country =
          Platform.environment['LIVE_GATEWAY_COUNTRY'] ??
          before.countries
              .firstWhere(
                (country) =>
                    country.issuable.contains(PremiumProtocol.vless) &&
                    country.issuable.contains(PremiumProtocol.awg),
                orElse: () => fail('no country with both protocols'),
              )
              .code;
      stdout.writeln('issuing $country');

      try {
        for (final protocol in PremiumProtocol.values) {
          final issued = await gateway.issue(
            key,
            installation,
            country: country,
            protocol: protocol,
          );
          switch (issued) {
            case Success(:final value):
              stdout.writeln(
                '${protocol.wire}: ${value.server.containers.single.containerName}, '
                'access until ${value.accessExpiresAt?.toUtc().toIso8601String()}',
              );
            case Failure(:final failure):
              fail('${protocol.wire} was not issued: $failure');
          }
        }
        final after = await gateway.account(key, installation);
        if (after case Success(:final value)) {
          stdout.writeln('devices after both: ${devices(value)}');
          expect(
            value.activeDevices,
            (before.activeDevices ?? 0) + 1,
            reason: 'a second issue replaces the first',
          );
        }
      } finally {
        final revoked = await gateway.revoke(
          key,
          installation,
          country: country,
        );
        stdout.writeln('revoked: ${revoked is Success<void>}');
        final last = await gateway.account(key, installation);
        if (last case Success(:final value)) {
          stdout.writeln('devices after revoke: ${devices(value)}');
        }
      }
    },
    skip: !_issueAsked || key.isEmpty
        ? 'LIVE_GATEWAY_ISSUE=1 and AMNEZIA_PREMIUM_KEY'
        : false,
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test(
    'a router file is issued with this key in it, then revoked',
    () async {
      final before = await account();
      stdout.writeln('devices before: ${before.activeDevices}');
      final taken = {
        for (final issue in before.issued)
          if (issue.isCountryConfig) issue.code,
      };
      final country =
          Platform.environment['LIVE_GATEWAY_COUNTRY'] ??
          before.countries
              .firstWhere(
                (country) => !taken.contains(country.code),
                orElse: () => fail('no country without a file'),
              )
              .code;
      stdout.writeln('issuing a router file for $country');

      try {
        switch (await gateway.routerFile(key, installation, country: country)) {
          case Success(:final value):
            stdout.writeln(
              'file: ${value.split('\n').length} lines, '
              'interface ${value.contains('[Interface]')}, '
              'peer ${value.contains('[Peer]')}, '
              'marker left ${value.contains(r'$WIREGUARD')}, '
              'subscription key left ${value.toLowerCase().contains('vpn://')}',
            );
            expect(value, contains('[Peer]'));
          case Failure(:final failure):
            fail('the file was not issued: $failure');
        }
        final after = await account();
        stdout.writeln(
          'devices after: ${after.activeDevices}, files: '
          '${[for (final issue in after.issued)
            if (issue.isCountryConfig) issue.code].join(' ')}',
        );
      } finally {
        final revoked = await gateway.revokeRouterFile(
          key,
          installation,
          country: country,
        );
        stdout.writeln('revoked: ${revoked is Success<void>}');
        final last = await gateway.account(key, installation);
        if (last case Success(:final value)) {
          stdout.writeln('devices after revoke: ${value.activeDevices}');
        }
      }
    },
    skip: !_issueAsked || key.isEmpty
        ? 'LIVE_GATEWAY_ISSUE=1 and AMNEZIA_PREMIUM_KEY'
        : false,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
