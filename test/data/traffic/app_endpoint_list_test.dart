import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/traffic/app_endpoint_list.dart';
import 'package:verqis_client/domain/server/server_catalog.dart';
import 'package:verqis_client/domain/server/subscription.dart';
import 'package:verqis_client/domain/traffic/app_endpoints.dart';
import 'package:verqis_client/domain/traffic/rule_group.dart';
import 'package:verqis_client/domain/traffic/rule_source.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';

void main() {
  group('the hosts the application fetches from', () {
    test('releases and the gateway are there with nothing added', () {
      final hosts = appEndpoints(serverGroups: const [], ruleGroups: const []);

      expect(
        [for (final endpoint in hosts) (endpoint.host, endpoint.use)],
        [
          ('github.com', AppEndpointUse.releases),
          ('release-assets.githubusercontent.com', AppEndpointUse.releases),
          ('gw.amnezia.org', AppEndpointUse.premiumGateway),
        ],
      );
    });

    test('a subscription brings its link and its fallback, under its name', () {
      final hosts = appEndpoints(
        serverGroups: const [
          ServerGroup(id: 'hand', name: 'By hand'),
          ServerGroup(
            id: 'sub',
            name: 'Work',
            source: SubscriptionSource(
              url: 'https://panel.example/sub/token',
              fallbackUrl: 'https://mirror.example/sub/token',
            ),
          ),
        ],
        ruleGroups: const [],
      );

      expect(
        hosts.where((endpoint) => endpoint.use == AppEndpointUse.subscription),
        const [
          AppEndpoint(
            host: 'panel.example',
            use: AppEndpointUse.subscription,
            label: 'Work',
          ),
          AppEndpoint(
            host: 'mirror.example',
            use: AppEndpointUse.subscription,
            label: 'Work',
          ),
        ],
      );
    });

    test('a list by link brings its host under its name', () {
      final hosts = appEndpoints(
        serverGroups: const [],
        ruleGroups: const [
          RuleGroup(id: 'hand', name: 'By hand'),
          RuleGroup(
            id: 'ads',
            name: 'Ads',
            source: RuleSource(
              url: 'https://lists.example/ads.txt',
              direction: RuleDirection.block,
            ),
          ),
        ],
      );

      expect(
        hosts.where((endpoint) => endpoint.use == AppEndpointUse.ruleList),
        const [
          AppEndpoint(
            host: 'lists.example',
            use: AppEndpointUse.ruleList,
            label: 'Ads',
          ),
        ],
      );
    });
  });
}
