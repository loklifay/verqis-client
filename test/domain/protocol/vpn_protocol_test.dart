import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('gatesStrictSplit', () {
    test('the AmneziaWG router and the XRay interface ask the owner', () {
      expect(
        VpnProtocol.values.where((protocol) => protocol.gatesStrictSplit),
        [
          VpnProtocol.awg,
          VpnProtocol.wireGuard,
          VpnProtocol.xray,
          VpnProtocol.ssXray,
        ],
      );
    });
  });
}
