import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/install/xray_core_version.dart';

void main() {
  group('the version a core prints', () {
    test('is read from the first line', () {
      expect(
        xrayCoreVersionOf(
          'Xray 26.10.31 (Xray, Penetrates Everything.) a4a3dff '
          '(go1.27.1 linux/amd64)\nA unified platform for anti-censorship.\n',
        ),
        (26, 10, 31),
      );
    });

    test('is nothing when the output is not a version', () {
      expect(xrayCoreVersionOf(''), isNull);
      expect(xrayCoreVersionOf('xray: command not found\n'), isNull);
    });
  });
}
