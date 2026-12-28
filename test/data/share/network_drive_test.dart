import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/share/network_drive.dart';

void main() {
  group('the shared name of a picked file', () {
    String? mapped(String letter) =>
        letter.toUpperCase() == 'Z:' ? r'\\nas\tools' : null;

    test('is the share behind a mapped letter', () {
      expect(
        sharedNameWith(r'Z:\bin\app.exe', mapped),
        r'\\nas\tools\bin\app.exe',
      );
      expect(sharedNameWith('z:/app.exe', mapped), r'\\nas\tools/app.exe');
    });

    test('is the path itself on a local drive', () {
      expect(sharedNameWith(r'C:\app.exe', mapped), r'C:\app.exe');
    });

    test('is the path itself when it already names a share', () {
      expect(
        sharedNameWith(r'\\nas\tools\app.exe', mapped),
        r'\\nas\tools\app.exe',
      );
    });
  });
}
