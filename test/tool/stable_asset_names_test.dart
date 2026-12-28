import 'package:flutter_test/flutter_test.dart';

import '../../tool/stable_asset_names.dart';

void main() {
  test('every file a release publishes gets a name without its version', () {
    const release = <String, String>{
      'verqis-2026.11.7+1-arm64-v8a.apk': 'verqis-android-arm64.apk',
      'verqis-2026.11.7+1-armeabi-v7a.apk': 'verqis-android-armv7.apk',
      'VerqisSetup-2026.11.7+1-x64.exe': 'verqis-windows-x64.exe',
      'VerqisSetup-2026.11.7+1-arm64.exe': 'verqis-windows-arm64.exe',
      'Verqis-2026.11.7+1-x64.msi': 'verqis-windows-x64.msi',
      'Verqis-2026.11.7+1-arm64.msi': 'verqis-windows-arm64.msi',
      'Verqis-2026.11.7+1-windows-x64.zip': 'verqis-windows-x64.zip',
      'Verqis-2026.11.7+1-windows-arm64.zip': 'verqis-windows-arm64.zip',
      'verqis_2026.11.7-1_amd64.deb': 'verqis-linux-x64.deb',
      'verqis_2026.11.7-1_arm64.deb': 'verqis-linux-arm64.deb',
      'verqis-2026.11.7-1.x86_64.rpm': 'verqis-linux-x64.rpm',
      'verqis-2026.11.7-1.aarch64.rpm': 'verqis-linux-arm64.rpm',
      'verqis-2026.11.7-1-x86_64.pkg.tar.zst': 'verqis-linux-x64.pkg.tar.zst',
      'verqis-2026.11.7-1-aarch64.pkg.tar.zst':
          'verqis-linux-arm64.pkg.tar.zst',
      'Verqis-2026.11.7+1-linux-x64.tar.zst': 'verqis-linux-x64.tar.zst',
      'Verqis-2026.11.7+1-linux-arm64.tar.zst': 'verqis-linux-arm64.tar.zst',
    };

    expect({for (final file in release.keys) file: stableName(file)}, release);
  });

  test('the store bundle and the manifest keep only their own names', () {
    expect(stableName('verqis-2026.11.7+1.aab'), isNull);
    expect(stableName('verqis-update.json'), isNull);
    expect(stableName('SHA256SUMS'), isNull);
  });
}
