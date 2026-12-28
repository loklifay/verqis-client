import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/domain/settings/privacy.dart';

void main() {
  test('who set the rules of a key hides as a name, or as the address an '
      'unnamed server is called by', () {
    expect(ruleIssuerPrivacy('Office'), PrivacyCategory.names);
    expect(ruleIssuerPrivacy('203.0.113.10'), PrivacyCategory.addresses);
    expect(ruleIssuerPrivacy('2001:db8::1'), PrivacyCategory.addresses);
  });
}
