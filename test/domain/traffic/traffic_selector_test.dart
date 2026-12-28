import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/domain/traffic/traffic_selector.dart';

void main() {
  group('what a selector leads to', () {
    const members = TrafficSelector(
      id: 's',
      name: 'S',
      mode: SelectorMode.manual,
      serverIds: ['ny', 'fra', 'hel'],
    );

    test('a manual one goes to the server picked here, if it is a member', () {
      expect(
        (selectorPick(members, chosen: 'fra')! as SelectorPickServer).serverId,
        'fra',
      );
      expect(
        (selectorPick(members, chosen: 'gone')! as SelectorPickServer).serverId,
        'ny',
      );
    });

    test('an automatic one for the session goes to the fastest answer', () {
      final auto = members.copyWith(mode: SelectorMode.auto);

      final pick = selectorPick(
        auto,
        answers: const {
          'ny': Duration(milliseconds: 118),
          'hel': Duration(milliseconds: 35),
          'elsewhere': Duration(milliseconds: 5),
        },
      );

      expect((pick! as SelectorPickServer).serverId, 'hel');
      expect(
        (selectorPick(auto)! as SelectorPickServer).serverId,
        'ny',
        reason: 'with nothing measured, the first member',
      );
    });

    test('an automatic one for the session passes by what it cannot reach', () {
      final auto = members.copyWith(mode: SelectorMode.auto);

      SelectorPick? pick(Set<String> fit) => selectorPick(
        auto,
        answers: const {
          'ny': Duration(milliseconds: 8),
          'hel': Duration(milliseconds: 55),
        },
        leadsTo: fit.contains,
      );

      expect((pick({'fra', 'hel'})! as SelectorPickServer).serverId, 'hel');
      expect((pick({'fra'})! as SelectorPickServer).serverId, 'fra');
      expect(pick({}), isNull);
    });

    test('a dynamic one hands every member to the balancer', () {
      final pick = selectorPick(
        members.copyWith(
          mode: SelectorMode.auto,
          autoPick: SelectorAutoPick.dynamic,
        ),
      );

      expect((pick! as SelectorPickBalance).serverIds, ['ny', 'fra', 'hel']);
      expect((pick as SelectorPickBalance).probeUrl, defaultSelectorProbeUrl);
    });

    test('direct and block need no server, the others one at least', () {
      const empty = TrafficSelector(id: 'e', name: 'E');

      expect(selectorPick(empty), isNull);
      expect(
        selectorPick(empty.copyWith(mode: SelectorMode.direct)),
        isA<SelectorPickDirect>(),
      );
      expect(
        selectorPick(empty.copyWith(mode: SelectorMode.block)),
        isA<SelectorPickBlock>(),
      );
    });
  });
}
