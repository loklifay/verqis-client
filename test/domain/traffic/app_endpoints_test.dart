import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/domain/traffic/app_endpoints.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';

TrafficRule _rule(RuleKind kind, String value, RuleDirection direction) =>
    parseRule(kind: kind, value: value, direction: direction)!;

const AppEndpoint _releases = AppEndpoint(
  host: 'github.com',
  use: AppEndpointUse.releases,
);

const AppEndpoint _subscription = AppEndpoint(
  host: 'panel.example.net',
  use: AppEndpointUse.subscription,
  label: 'Work',
);

const AppEndpoint _byAddress = AppEndpoint(
  host: '203.0.113.7',
  use: AppEndpointUse.ruleList,
  label: 'Lists',
);

const List<AppEndpoint> _all = [_releases, _subscription, _byAddress];

void main() {
  group('which endpoints a rule takes', () {
    test(
      'blocking and both ways past the tunnel take, the tunnel does not',
      () {
        for (final direction in RuleDirection.values) {
          final rule = _rule(RuleKind.zone, 'github.com', direction);
          expect(
            endpointsTakenBy(rule, _all),
            direction == RuleDirection.tunnel ? isEmpty : [_releases],
            reason: direction.name,
          );
        }
      },
    );

    test('a zone takes the names under it, a name only itself', () {
      expect(
        endpointsTakenBy(
          _rule(RuleKind.zone, 'example.net', RuleDirection.block),
          _all,
        ),
        [_subscription],
      );
      expect(
        endpointsTakenBy(
          _rule(RuleKind.domain, 'example.net', RuleDirection.block),
          _all,
        ),
        isEmpty,
      );
    });

    test('a pattern is matched against the name', () {
      expect(
        endpointsTakenBy(
          _rule(RuleKind.regex, r'^panel\.', RuleDirection.bypass),
          _all,
        ),
        [_subscription],
      );
    });

    test('a subnet takes an endpoint given by address and no name', () {
      expect(
        endpointsTakenBy(
          _rule(RuleKind.ip, '203.0.113.0/24', RuleDirection.block),
          _all,
        ),
        [_byAddress],
      );
    });

    test('a set takes nothing, its names are unknown before it loads', () {
      expect(
        endpointsTakenBy(
          _rule(RuleKind.geosite, 'github', RuleDirection.block),
          _all,
        ),
        isEmpty,
      );
    });
  });

  group('an endpoint read off a link', () {
    test('keeps the host in punycode and drops the rest', () {
      expect(
        AppEndpoint.of(
          'https://Панель.example/sub/token?x=1',
          AppEndpointUse.subscription,
          label: 'Work',
        ),
        const AppEndpoint(
          host: 'xn--80aksgi6f.example',
          use: AppEndpointUse.subscription,
          label: 'Work',
        ),
      );
    });

    test('keeps an address as an address', () {
      expect(
        AppEndpoint.of(
          'https://[2001:db8::1]:8443/list',
          AppEndpointUse.ruleList,
        )?.host,
        '2001:db8::1',
      );
    });

    test('is null for a link without a host', () {
      expect(AppEndpoint.of('not a link', AppEndpointUse.ruleList), isNull);
    });
  });
}
