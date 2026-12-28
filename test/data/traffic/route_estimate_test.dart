import 'package:verqis_client/data/geo/geo_sets.dart';
import 'package:verqis_client/data/traffic/route_estimate.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:flutter_test/flutter_test.dart';

const GeoSets _geo = GeoSets(
  countries: <String>['ru', 'by'],
  categories: <String>[],
  prefixes: <String, int>{'ru': 22739, 'by': 544},
);

TrafficRule _address(String value, RuleDirection direction) =>
    TrafficRule(kind: RuleKind.ip, value: value, direction: direction);

TrafficRule _country(String code, RuleDirection direction) =>
    TrafficRule(kind: RuleKind.geoip, value: code, direction: direction);

TrafficPolicy _policy(
  List<TrafficRule> rules, {
  RuleDirection defaultDirection = RuleDirection.tunnel,
}) => TrafficPolicy(
  rules: rules,
  defaultDirection: defaultDirection,
  rulesEnabled: true,
);

RouteEstimate? _estimate(
  TrafficPolicy policy, {
  VpnProtocol? protocol = VpnProtocol.awg,
  bool onDesktop = true,
}) => estimateRoutes(
  policy,
  protocol: protocol,
  onDesktop: onDesktop,
  routesNames: true,
  geo: _geo,
);

void main() {
  group('what the rules cost the routing table', () {
    test('one address is one range', () {
      final estimate = _estimate(
        _policy([_address('203.0.113.0/24', RuleDirection.bypass)]),
      );

      expect(estimate?.named, 1);
      expect(estimate?.countries, 0);
      expect(estimate?.total, 1);
    });

    test('one country is every range the table holds for it', () {
      final estimate = _estimate(
        _policy([_country('ru', RuleDirection.bypass)]),
      );

      expect(estimate?.countries, 22739);
      expect(estimate?.total, greaterThan(routeNoticeAbove));
    });

    test('a refused country is a filter and costs no route', () {
      final estimate = _estimate(
        _policy([
          _country('ru', RuleDirection.block),
          _country('by', RuleDirection.bypass),
        ]),
      );

      expect(estimate?.countries, 544);
    });

    test('a country this build has no table for costs nothing', () {
      final estimate = _estimate(
        _policy([_country('cn', RuleDirection.bypass)]),
      );

      expect(estimate?.countries, 0);
    });

    test('only the rules that disagree with the default are counted', () {
      final estimate = _estimate(
        _policy([
          _address('203.0.113.0/24', RuleDirection.tunnel),
          _address('198.51.100.0/24', RuleDirection.bypass),
        ]),
      );

      expect(estimate?.named, 1);
    });

    test(
      'the inverted mode is named, because the table grows past the list',
      () {
        final listed = _estimate(
          _policy([_address('203.0.113.0/24', RuleDirection.bypass)]),
        );
        final chosen = _estimate(
          _policy([
            _address('203.0.113.0/24', RuleDirection.tunnel),
          ], defaultDirection: RuleDirection.bypass),
        );

        expect(listed?.inverted, isTrue);
        expect(chosen?.inverted, isFalse);
      },
    );
  });

  group('where nothing becomes a route', () {
    test('the core decides for XRay and no figure is offered', () {
      expect(
        _estimate(
          _policy([_country('ru', RuleDirection.bypass)]),
          protocol: VpnProtocol.xray,
        ),
        isNull,
      );
    });

    test('the Android classifier decides and no figure is offered', () {
      expect(
        _estimate(
          _policy([_country('ru', RuleDirection.bypass)]),
          onDesktop: false,
        ),
        isNull,
      );
    });

    test('a policy that is switched off names nothing', () {
      final estimate = _estimate(
        TrafficPolicy(
          rules: [_country('ru', RuleDirection.bypass)],
          rulesEnabled: false,
        ),
      );

      expect(estimate?.isEmpty, isTrue);
    });
  });
}
