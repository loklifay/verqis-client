import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/traffic/resolver_comparison_codec.dart';
import 'package:verqis_client/domain/traffic/resolver_comparison.dart';

void main() {
  test('both sides are read as every engine writes them', () {
    final comparison = parseResolverComparison(
      '{"tunnel":{"resolver":"1.1.1.1","status":"answered","rcode":0,'
      '"addresses":["104.16.0.1"]},'
      '"network":{"status":"none","rcode":0}}',
    );

    expect(comparison?.tunnel.resolver, '1.1.1.1');
    expect(comparison?.tunnel.addresses, ['104.16.0.1']);
    expect(comparison?.network.status, ResolverStatus.none);
    expect(comparison?.network.resolver, isNull);
  });

  test('each family keeps its own code, and a missing one is silence', () {
    final comparison = parseResolverComparison(
      '{"tunnel":{"status":"answered","rcode":0,"rcodeA":2,"rcodeAAAA":0},'
      '"network":{"status":"answered","rcode":0,"rcodeA":0}}',
    );

    expect(comparison?.tunnel.rcodeA, rcodeServerFailure);
    expect(comparison?.tunnel.rcodeAaaa, rcodeSuccess);
    expect(comparison?.network.rcodeA, rcodeSuccess);
    expect(comparison?.network.rcodeAaaa, isNull);
  });

  test('an answer cut short is marked, and one without the mark is whole', () {
    final comparison = parseResolverComparison(
      '{"tunnel":{"status":"answered"},'
      '"network":{"status":"answered","truncated":true}}',
    );

    expect(comparison?.tunnel.truncated, isFalse);
    expect(comparison?.network.truncated, isTrue);
  });

  test('a missing code reads as success', () {
    final comparison = parseResolverComparison(
      '{"tunnel":{"status":"answered"},"network":{"status":"silent"}}',
    );

    expect(comparison?.tunnel.rcode, rcodeSuccess);
  });

  test('half an answer is no answer', () {
    expect(parseResolverComparison('{"tunnel":{"status":"answered"}}'), isNull);
    expect(
      parseResolverComparison(
        '{"tunnel":{"status":"maybe"},"network":{"status":"none"}}',
      ),
      isNull,
    );
    expect(parseResolverComparison('not json'), isNull);
    expect(parseResolverComparison(null), isNull);
  });
}
