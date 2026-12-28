import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../data/config/config_fixtures.dart';

/// A default of «past the tunnel» with no rule the other way.
const TrafficPolicy _empties = TrafficPolicy.of(
  session: SessionPolicy(
    rules: SessionRules(
      rulesEnabled: true,
      defaultDirection: RuleDirection.bypass,
    ),
  ),
);

void main() {
  final awgServer = decodeServer(id: 'a', json: amneziaServerJson());

  UnusedTunnel unused({
    required bool onDesktop,
    TrafficPolicy policy = _empties,
    bool ipv6Enters = false,
    Server? server,
  }) {
    final container = ProviderContainer(
      overrides: [
        activeServerProvider.overrideWith((ref) => server ?? awgServer),
        effectiveTrafficPolicyProvider.overrideWith((ref) => policy),
        onDesktopHostProvider.overrideWith((ref) => onDesktop),
        nameRoutingProvider.overrideWith((ref) => true),
        ipv6EntersTheTunnelProvider.overrideWith((ref) => ipv6Enters),
      ],
    );
    addTearDown(container.dispose);
    return container.read(unusedTunnelProvider);
  }

  test('the classifier honours the default, so the tunnel is left empty', () {
    expect(unused(onDesktop: false), UnusedTunnel.carriesNothing);
  });

  test('the WireGuard interface cannot, so the default is said to be idle', () {
    expect(unused(onDesktop: true), UnusedTunnel.choiceIgnored);
  });

  test('IPv6 routed into the tunnel keeps it from being called empty', () {
    expect(unused(onDesktop: false, ipv6Enters: true), UnusedTunnel.no);
    expect(unused(onDesktop: true, ipv6Enters: true), UnusedTunnel.no);
  });

  test('the desktop split driver carries the chosen applications', () {
    final policy = _empties.copyWith(
      appsEnabled: true,
      appsMode: AppsMode.onlyListed,
      appPaths: [r'C:\Program Files\Browser\browser.exe'],
    );

    expect(unused(onDesktop: true, policy: policy), UnusedTunnel.no);
  });

  test('Android cannot split by application, so the row stands', () {
    final policy = _empties.copyWith(
      appsEnabled: true,
      appsMode: AppsMode.onlyListed,
      appPackages: ['org.example.browser'],
    );

    expect(
      unused(onDesktop: false, policy: policy),
      UnusedTunnel.carriesNothing,
    );
  });

  test('a session with no server has nothing to say', () {
    final container = ProviderContainer(
      overrides: [activeServerProvider.overrideWith((ref) => null)],
    );
    addTearDown(container.dispose);

    expect(container.read(unusedTunnelProvider), UnusedTunnel.no);
  });

  test('a tunnel that carries something is not the empty case', () {
    final policy = _empties.copyWith(
      rules: [
        const TrafficRule(
          kind: RuleKind.domain,
          value: 'example.com',
          direction: RuleDirection.tunnel,
        ),
      ],
    );

    expect(unused(onDesktop: false, policy: policy), UnusedTunnel.no);
  });
}
