import 'package:flutter_test/flutter_test.dart';

import '../../tool/windows_arch.dart';

void main() {
  test('the architecture comes out of the arguments and the rest stays', () {
    final (fallback, untouched) = takeArch(<String>['--culture', 'en-us']);
    expect(fallback, WindowsArch.x64);
    expect(untouched, <String>['--culture', 'en-us']);

    final (named, rest) = takeArch(<String>['--arch', 'arm64', '0.14.1']);
    expect(named, WindowsArch.arm64);
    expect(rest, <String>['0.14.1']);
  });

  test('each toolchain gets its own name for the machine', () {
    expect(WindowsArch.arm64.serviceBin, '../verqis-service/bin/arm64');
    expect(WindowsArch.x64.serviceBin, '../verqis-service/bin/amd64');
    expect(
      WindowsArch.x64.flutterBundle('Release'),
      'build/windows/x64/runner/Release',
    );
    expect(WindowsArch.arm64.machine, 43620);
  });
}
