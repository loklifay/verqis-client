import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';
import 'package:verqis_client/features/import/lan_ports_setting.dart';

void main() {
  test('the service is told the whole list, the empty one included', () {
    final (method, params) = const LanPortsSetting().request([8421]);

    expect(method, ServiceProtocol.methodLocalPorts);
    expect(params, {
      'ports': [8421],
    });
    expect(const LanPortsSetting().request(const []).$2, {'ports': <int>[]});
  });
}
