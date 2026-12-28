import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/install/legacy_names.dart';

void main() {
  group('a path of Verqis', () {
    test('is found where an older client put it', () {
      expect(
        legacyPathOf('/opt/verqis/access-limits/state'),
        '/opt/amnezia/access-limits/state',
      );
    });

    // The original's own files never had another place.
    test('of the original is no path of Verqis', () {
      expect(
        legacyPathOf('/opt/amnezia/awg/awg0.conf'),
        '/opt/amnezia/awg/awg0.conf',
      );
    });

    test('is tested in both places', () {
      expect(
        testEitherPath('-f', '/opt/verqis/patches/keyExpiry.sh'),
        '{ test -f /opt/verqis/patches/keyExpiry.sh || '
        'test -f /opt/amnezia/patches/keyExpiry.sh; }',
      );
    });
  });

  group('a rule label', () {
    test('carries the word an older client gave it', () {
      expect(legacyRuleLabelOf('verqis-isolate'), 'amnezia-isolate');
    });

    test('of a container the original names keeps that name', () {
      expect(ruleTagsOf('verqis-rate', 'amnezia-xray'), [
        'verqis-rate:amnezia-xray:',
        'amnezia-rate:amnezia-xray:',
      ]);
    });

    test('of the second entrance takes its older name as well', () {
      expect(ruleTagsOf('verqis-forward', 'verqis-awg-alt'), [
        'verqis-forward:verqis-awg-alt:',
        'amnezia-forward:verqis-awg-alt:',
        'verqis-forward:amnezia-awg-alt:',
        'amnezia-forward:amnezia-awg-alt:',
      ]);
    });
  });
}
