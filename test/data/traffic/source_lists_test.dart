import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/traffic/rule_list_format.dart';
import 'package:verqis_client/data/traffic/source_lists.dart';
import 'package:verqis_client/domain/traffic/rule_source.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';

TrafficRule _rule(
  RuleKind kind,
  String value, [
  RuleDirection direction = RuleDirection.bypass,
]) => TrafficRule(kind: kind, value: value, direction: direction);

void main() {
  group('splitting a fetched list', () {
    test('names and zones go to files, the rest stays rules', () {
      final split = splitSourceRules([
        _rule(RuleKind.domain, 'cdn.example'),
        _rule(RuleKind.zone, 'example'),
        _rule(RuleKind.ip, '203.0.113.0/24'),
        _rule(RuleKind.regex, r'^ads\.'),
      ], RuleDirection.bypass);

      expect(split.lists.map((part) => part.direction), [RuleDirection.bypass]);
      expect(
        split.lists.single.write.description,
        writeRuleList(names: ['cdn.example'], zones: ['example']).description,
      );
      expect(split.inline.map((rule) => rule.value), [
        '203.0.113.0/24',
        r'^ads\.',
      ]);
    });

    test('the exceptions follow the list of its own direction', () {
      final split = splitSourceRules([
        _rule(RuleKind.zone, 'good.ads.example', RuleDirection.tunnel),
        _rule(RuleKind.zone, 'ads.example', RuleDirection.block),
      ], RuleDirection.block);

      expect(split.lists.map((part) => part.direction), [
        RuleDirection.block,
        RuleDirection.tunnel,
      ]);
    });

    test('a list of addresses alone has no file', () {
      final split = splitSourceRules([
        _rule(RuleKind.ip, '203.0.113.0/24'),
      ], RuleDirection.bypass);

      expect(split.lists, isEmpty);
      expect(split.inline, hasLength(1));
    });
  });

  group('the size a fetched list may have', () {
    test('names past the cap of the policy still fit their file', () {
      expect(
        sourceSizeFailure([
          for (var index = 0; index <= ruleSourceMaxRules; index++)
            _rule(RuleKind.zone, 'site$index.example'),
        ]),
        isNull,
      );
    });

    test('addresses keep the cap of the policy', () {
      expect(
        sourceSizeFailure([
          for (var index = 0; index <= ruleSourceMaxRules; index++)
            _rule(RuleKind.ip, '10.${index >> 8 & 255}.${index & 255}.0/24'),
        ]),
        RuleSourceFailure.tooLarge,
      );
    });

    test('names past the cap of a file are too many', () {
      expect(
        sourceSizeFailure([
          for (var index = 0; index <= ruleListMaxEntries; index++)
            _rule(RuleKind.domain, 'site$index.example'),
        ]),
        RuleSourceFailure.tooLarge,
      );
    });
  });

  test('a list read off another isolate comes back split', () async {
    final read = await readSourceLists(
      'example.ru\n203.0.113.0/24\n',
      direction: RuleDirection.bypass,
    );

    expect(read.failure, isNull);
    expect(read.lists?.lists.single.write.description.entries, 1);
    expect(read.lists?.inline.single.value, '203.0.113.0/24');
  });

  test('a list with nothing readable in it is unreadable', () async {
    final read = await readSourceLists(
      '# a comment\n',
      direction: RuleDirection.bypass,
    );

    expect(read.failure, RuleSourceFailure.unreadable);
  });
}
