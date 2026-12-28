import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';
import 'package:verqis_client/features/traffic/invisibility_setting.dart';

void main() {
  test('invisibility says the switch to the service, either way', () {
    final (method, params) = const InvisibilitySetting().request(false);

    expect(method, ServiceProtocol.methodInvisibility);
    expect(params, {'enabled': false});
  });
}
