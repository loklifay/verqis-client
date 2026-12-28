import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/traffic/dpi_presets.dart';
import 'package:verqis_client/data/traffic/session_dpi.dart';
import 'package:verqis_client/data/tunnel/tunnel_config_codec.dart';
import 'package:verqis_client/domain/traffic/dpi_service.dart';
import 'package:verqis_client/domain/traffic/dpi_strategy.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';

import '../config/config_fixtures.dart';

void main() {
  final bypassing = TrafficPolicy(
    rulesEnabled: true,
    rules: [
      TrafficRule(
        kind: RuleKind.zone,
        value: 'rutracker.org',
        direction: RuleDirection.bypassDpi,
      ),
    ],
  );

  SessionDpi carrierOf(
    Map<String, Object?> server, {
    TrafficPolicy policy = TrafficPolicy.empty,
    bool onDesktop = false,
    bool engineReady = false,
    Set<DpiService> services = const {},
  }) => switch (buildTunnelConfig(
    decodeServer(id: 'a', json: server),
    policy: policy,
    onDesktop: onDesktop,
    routesNames: true,
    dpiStrategy: const DpiStrategy(tls: DpiStream(split: ['1'])),
    dpiEngineReady: engineReady,
    services: dpiServiceStrategies(services, streamFakeAccepted: true),
  )) {
    Success(:final value) => sessionDpiOf(value),
    Failure(:final failure) => throw failure,
  };

  test('the router of a phone acts for a rule or a service, not for a set '
      'alone', () {
    expect(carrierOf(amneziaServerJson()), SessionDpi.none);
    expect(
      carrierOf(amneziaServerJson(), policy: bypassing),
      SessionDpi.router,
    );
    expect(
      carrierOf(amneziaServerJson(), services: {DpiService.youtube}),
      SessionDpi.router,
    );
  });

  test('the XRay core acts where a rule leads past the DPI', () {
    expect(carrierOf(xrayIssuedServerJson()), SessionDpi.none);
    expect(
      carrierOf(xrayIssuedServerJson(), policy: bypassing),
      SessionDpi.core,
    );
    expect(
      carrierOf(xrayIssuedServerJson(), policy: bypassing, onDesktop: true),
      SessionDpi.core,
    );
  });

  test('a desktop session left to the component has no carrier of its own', () {
    expect(
      carrierOf(
        xrayIssuedServerJson(),
        policy: bypassing,
        onDesktop: true,
        engineReady: true,
      ),
      SessionDpi.none,
    );
    expect(
      carrierOf(amneziaServerJson(), policy: bypassing, onDesktop: true),
      SessionDpi.none,
    );
  });
}
