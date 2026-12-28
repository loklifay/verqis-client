import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/traffic/rule_translation.dart';
import 'package:verqis_client/domain/connection/live_answer.dart';
import 'package:verqis_client/features/home/live_reconfigure_providers.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('open flows keep their way', () {
    Map<String, Object?> config(
      String protocol, {
      Object? rules,
      Object? apps,
    }) => {
      ConfigKeys.protocol: protocol,
      SplitTunnelKeys.domainRules: ?rules,
      SplitTunnelKeys.apps: ?apps,
    };

    test('after new rules taken in place', () {
      expect(
        openFlowsKeepTheirWay(
          config('awg', rules: ['a']),
          config('awg', rules: ['b']),
          LiveAnswer.taken,
        ),
        isTrue,
      );
    });

    test('not after a session that raised its way out anew for them', () {
      expect(
        openFlowsKeepTheirWay(
          config('awg', rules: ['a'], apps: ['one']),
          config('awg', rules: ['b'], apps: ['two']),
          const LiveAnswer(applied: true, flowsDropped: true),
        ),
        isFalse,
      );
    });

    test('not when the rules are the same', () {
      expect(
        openFlowsKeepTheirWay(
          config('awg', rules: ['a']),
          config('awg', rules: ['a']),
          LiveAnswer.taken,
        ),
        isFalse,
      );
    });
  });
}
