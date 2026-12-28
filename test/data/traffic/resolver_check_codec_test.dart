import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/traffic/resolver_check_codec.dart';
import 'package:verqis_client/domain/traffic/resolver_check.dart';

void main() {
  test('a resolver that answered keeps both times', () {
    expect(
      parseResolverCheck('{"firstMillis":84,"repeatMillis":0}'),
      const ResolverCheck(
        first: Duration(milliseconds: 84),
        repeat: Duration.zero,
      ),
    );
    expect(parseResolverCheck('{"firstMillis":84}')?.repeat, isNull);
  });

  test('a failed stage keeps its reason and the name it was given', () {
    final check = parseResolverCheck(
      '{"stage":"certificate","reason":"name","issuedTo":"dns.example.net"}',
    );

    expect(check?.answers, isFalse);
    expect(
      check,
      const ResolverCheck(
        failedAt: ResolverStage.certificate,
        failure: ResolverStageFailure.name,
        issuedTo: 'dns.example.net',
      ),
    );
  });

  test('a reason this build does not know still fails its stage', () {
    expect(
      parseResolverCheck('{"stage":"tls","reason":"later"}'),
      const ResolverCheck(failedAt: ResolverStage.tls),
    );
  });

  test('what says neither a stage nor a time is no verdict', () {
    for (final encoded in [
      null,
      '',
      'nonsense',
      '{}',
      '{"stage":"later"}',
      '{"reason":"silent"}',
    ]) {
      expect(parseResolverCheck(encoded), isNull, reason: '$encoded');
    }
  });
}
