import 'package:verqis_client/data/traffic/route_explanation_codec.dart';
import 'package:verqis_client/domain/traffic/route_explanation.dart';
import 'package:verqis_client/domain/traffic/rule_group.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('what an engine answers about a route', () {
    test('the classifier names the rule and what it learned', () {
      final explanation = parseRouteExplanation(
        '{"engine":"classifier","explanations":[{"address":"5.8.0.1",'
        '"direction":"bypassDpi","reason":"rule",'
        '"rule":{"kind":"zone","value":"example.ru"},"learned":true}]}',
      );

      expect(explanation?.engine, RouteEngine.classifier);
      expect(explanation?.verdicts, [
        const RouteVerdict(
          address: '5.8.0.1',
          direction: RouteDirection.bypassDpi,
          reason: RouteReason.rule,
          ruleKind: RuleKind.zone,
          ruleValue: 'example.ru',
          learned: true,
        ),
      ]);
    });

    test('the service names the rule of another name on a shared address', () {
      final explanation = parseRouteExplanation(
        '{"engine":"service","explanations":[{"address":"198.51.100.7",'
        '"direction":"bypass","reason":"rule",'
        '"rule":{"kind":"zone","value":"ru"},"sharedAddress":true}]}',
      );

      expect(explanation?.verdicts, [
        const RouteVerdict(
          address: '198.51.100.7',
          direction: RouteDirection.bypass,
          reason: RouteReason.rule,
          ruleKind: RuleKind.zone,
          ruleValue: 'ru',
          sharedAddress: true,
        ),
      ]);
    });

    test('an including list of programs is said apart from the verdicts', () {
      const verdict =
          '"explanations":[{"address":"192.0.2.1","direction":"bypass",'
          '"reason":"default"}]';

      expect(
        parseRouteExplanation(
          '{"engine":"service",$verdict,"chosenInTunnel":true}',
        )?.chosenInTunnel,
        isTrue,
      );
      expect(
        parseRouteExplanation('{"engine":"service",$verdict}')?.chosenInTunnel,
        isFalse,
      );
    });

    test('what the session does with the app asked about is read beside', () {
      const verdict =
          '"explanations":[{"address":"192.0.2.1","direction":"tunnel",'
          '"reason":"default"}]';

      final blocked = parseRouteExplanation(
        '{"engine":"classifier",$verdict,'
        '"app":{"verdict":"blocked","reason":"network","network":"cellular"}}',
      )?.app;
      final paused = parseRouteExplanation(
        '{"engine":"service",$verdict,'
        '"app":{"verdict":"rules","pausedUntil":1800000000000}}',
      )?.app;

      expect(blocked?.verdict, AppRouteVerdict.blocked);
      expect(blocked?.reason, AppBlockReason.network);
      expect(blocked?.network, AppBlockNetwork.cellular);
      expect(paused?.verdict, AppRouteVerdict.rules);
      expect(
        paused?.pausedUntil,
        DateTime.fromMillisecondsSinceEpoch(1800000000000, isUtc: true),
      );
      expect(
        parseRouteExplanation(
          '{"engine":"service",$verdict,"app":{"verdict":"later"}}',
        )?.app,
        isNull,
      );
      expect(
        parseRouteExplanation('{"engine":"service",$verdict}')?.app,
        isNull,
      );
    });

    test('what the verdict of an app rests on is read with it', () {
      AppRoute? read(String fields) => parseRouteExplanation(
        '{"engine":"service","explanations":[{"address":"192.0.2.1",'
        '"direction":"tunnel","reason":"default"}],'
        '"app":{"verdict":"bypass"$fields}}',
      )?.app;

      expect(read(',"folder":"/opt/games/"')?.folder, '/opt/games/');
      expect(read(',"owner":"com.example.chat"')?.owner, 'com.example.chat');
      expect(read(',"leftOut":true')?.leftOut, isTrue);
      expect(read(',"pending":true')?.pending, isTrue);
      final plain = read('');
      expect(plain?.folder ?? plain?.owner, isNull);
      expect((plain?.leftOut, plain?.pending), (false, false));
    });

    // The core knows the routing rule and nothing finer.
    test('the core is read through the tag the client wrote', () {
      final explanation = parseRouteExplanation(
        '{"engine":"xray","explanations":['
        '{"address":"2.144.1.1","outbound":"block","ruleTag":"amnezia:geoip:block:ir","matched":true},'
        '{"address":"198.51.100.7","outbound":"direct","ruleTag":"amnezia:zone:bypassDpi","matched":true},'
        '{"address":"192.0.2.1","outbound":"direct","ruleTag":"theirs","matched":true},'
        '{"address":"192.0.2.2","outbound":"proxy","matched":false}]}',
      );

      expect(explanation?.verdicts, [
        const RouteVerdict(
          address: '2.144.1.1',
          direction: RouteDirection.block,
          reason: RouteReason.rule,
          ruleKind: RuleKind.geoip,
          ruleValue: 'ir',
        ),
        const RouteVerdict(
          address: '198.51.100.7',
          direction: RouteDirection.bypassDpi,
          reason: RouteReason.rule,
          ruleKind: RuleKind.zone,
        ),
        const RouteVerdict(
          address: '192.0.2.1',
          direction: RouteDirection.bypass,
          reason: RouteReason.foreignRule,
        ),
        const RouteVerdict(
          address: '192.0.2.2',
          direction: RouteDirection.tunnel,
          reason: RouteReason.byDefault,
        ),
      ]);
    });

    test('the service answers routes by prefix and names its resolver', () {
      final explanation = parseRouteExplanation(
        '{"engine":"service","explanations":['
        '{"address":"192.168.1.5","direction":"bypass","reason":"route","prefix":"192.168.0.0/16"},'
        '{"address":"2001:db8::1","direction":"bypass","reason":"family"}],'
        '"resolver":{"route":"named","address":"10.0.0.53"}}',
      );

      expect(explanation?.verdicts.first.prefix, '192.168.0.0/16');
      expect(explanation?.verdicts.last.reason, RouteReason.family);
      expect(explanation?.resolver, ResolverRoute.named);
      expect(explanation?.resolverAddress, '10.0.0.53');
    });

    test('both engines say a record of the profile answers', () {
      for (final engine in ['service', 'classifier']) {
        final explanation = parseRouteExplanation(
          '{"engine":"$engine","explanations":['
          '{"direction":"tunnel","reason":"default"}],'
          '"resolver":{"route":"record"}}',
        );

        expect(explanation?.resolver, ResolverRoute.record);
      }
    });

    test('a name with nobody to ask is told apart', () {
      final explanation = parseRouteExplanation(
        '{"engine":"classifier","explanations":['
        '{"direction":"tunnel","reason":"default"}],'
        '"resolver":{"route":"none"}}',
      );

      expect(explanation?.resolver, ResolverRoute.none);
    });

    test('both engines name the tunnel subnet by its prefix', () {
      for (final engine in ['service', 'classifier']) {
        final explanation = parseRouteExplanation(
          '{"engine":"$engine","explanations":['
          '{"address":"10.8.1.5","direction":"tunnel","reason":"tunnelSubnet","prefix":"10.8.1.0/24"}]}',
        );

        expect(explanation?.verdicts.single.reason, RouteReason.tunnelSubnet);
        expect(explanation?.verdicts.single.prefix, '10.8.1.0/24');
      }
    });

    test('an answer that cannot be read whole is no answer', () {
      expect(parseRouteExplanation(null), isNull);
      expect(parseRouteExplanation('{'), isNull);
      expect(
        parseRouteExplanation('{"engine":"else","explanations":[]}'),
        isNull,
      );
      expect(
        parseRouteExplanation(
          '{"engine":"classifier","explanations":[{"direction":"sideways","reason":"rule"}]}',
        ),
        isNull,
      );
      expect(routeExplanationOf(const {}), isNull);
    });
  });
}
