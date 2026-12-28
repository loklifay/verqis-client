import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/geo/geo_download.dart';

void main() {
  group('the digest a release publishes', () {
    /// The file is `<sha256>  <name>`, as `sha256sum` writes it.
    test('is the hash at the head of the line, in lower case', () {
      expect(digestOf('${'A' * 64}  geoip.dat\n'), 'a' * 64);
    });

    test('is nothing when the file is not one', () {
      expect(digestOf('404: Not Found'), isNull);
      expect(digestOf('${'a' * 63}  geoip.dat'), isNull);
      expect(digestOf(''), isNull);
    });
  });
}
