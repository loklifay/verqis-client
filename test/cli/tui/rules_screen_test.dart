import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/cli/tui/rules_screen.dart';
import 'package:verqis_client/cli/tui/terminal.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';

import 'tui_harness.dart';

void main() {
  late TuiHarness harness;

  setUp(() => harness = TuiHarness());

  tearDown(() => harness.close());

  Future<TrafficPolicy> policy() async =>
      switch (await harness.fixture.workspace.traffic.load()) {
        Success(:final value) => value,
        Failure() => TrafficPolicy.empty,
      };

  Future<void> openRules() => harness.open(TuiRulesScreen(harness.app));

  Future<void> add(String typed) async {
    await harness.console.letter('a');
    await harness.console.type(typed);
    await harness.console.key(TuiKey.enter);
  }

  test('a policy without rules says there is nothing', () async {
    await openRules();

    expect(harness.console.text, contains(harness.strings.commonNothingFound));

    await harness.quit();
  });

  test(
    'Enter on the switch turns the rules over and tells the window',
    () async {
      final before = (await policy()).rulesEnabled;
      await openRules();

      await harness.console.key(TuiKey.enter);

      expect((await policy()).rulesEnabled, !before);
      await harness.fixture.service.heard(ServiceProtocol.methodReload);
      expect(harness.methods, contains(ServiceProtocol.methodReload));

      await harness.quit();
    },
  );

  test('Enter on the direction turns the default over', () async {
    final before = (await policy()).defaultDirection;
    await openRules();

    await harness.console.key(TuiKey.down);
    await harness.console.key(TuiKey.enter);

    expect((await policy()).defaultDirection, isNot(before));

    await harness.quit();
  });

  group('adding', () {
    test('a rule that was not written is said so, not echoed', () async {
      harness.fixture.trafficStore.saveFailure = const StorageFailure(
        StorageFailureReason.writeFailed,
      );
      await openRules();

      await add('example.com');

      expect((await policy()).rules, isEmpty);
      expect(
        harness.console.text,
        contains(harness.strings.failureStorageWriteFailed),
      );
      expect(
        harness.console.text,
        isNot(contains('${harness.strings.ruleKindDomain}: example.com')),
      );

      await harness.quit();
    });

    test('a name goes the other way than the default', () async {
      await openRules();

      await add('example.com');

      final saved = await policy();
      expect(saved.rules.single.kind, RuleKind.zone);
      expect(saved.rules.single.value, 'example.com');
      expect(saved.rules.single.direction, isNot(saved.defaultDirection));
      expect(
        harness.console.text,
        contains('${harness.strings.ruleKindZone}: example.com'),
      );

      await harness.quit();
    });

    test(
      'an address is read as an address and a bare word as a zone',
      () async {
        await openRules();

        await add('10.0.0.0/8');
        await add('ru');

        expect(<RuleKind>[
          for (final rule in (await policy()).rules) rule.kind,
        ], unorderedEquals(<RuleKind>[RuleKind.ip, RuleKind.zone]));

        await harness.quit();
      },
    );

    test('what cannot be a rule is refused', () async {
      await openRules();

      await add('bad..name');

      expect((await policy()).rules, isEmpty);

      await harness.quit();
    });

    test('an empty answer adds nothing', () async {
      await openRules();

      await harness.console.letter('a');
      await harness.console.key(TuiKey.enter);

      expect((await policy()).rules, isEmpty);

      await harness.quit();
    });
  });

  group('a rule', () {
    Future<void> openOnRule() async {
      await openRules();
      await add('example.com');
      // Past the direction and the blank line under it.
      await harness.console.key(TuiKey.down);
      await harness.console.key(TuiKey.down);
    }

    test('Enter turns it off without taking it away', () async {
      await openOnRule();

      await harness.console.key(TuiKey.enter);

      expect((await policy()).rules.single.enabled, isFalse);
      expect(harness.console.text, contains('○ example.com'));

      await harness.quit();
    });

    test('d asks first, and only a yes takes it away', () async {
      await openOnRule();

      await harness.console.letter('d');
      expect(
        harness.console.text,
        contains('${harness.strings.commonDelete} example.com [y/n]: ▏'),
      );
      await harness.console.type('n');
      await harness.console.key(TuiKey.enter);
      expect((await policy()).rules, hasLength(1));

      await harness.console.letter('d');
      await harness.console.type('y');
      await harness.console.key(TuiKey.enter);
      expect((await policy()).rules, isEmpty);

      await harness.quit();
    });
  });
}
