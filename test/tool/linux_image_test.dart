import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the Linux packages are built by the Flutter everything else is', () {
    String? pinned(String path, String pattern) =>
        RegExp(pattern).firstMatch(File(path).readAsStringSync())?.group(1);

    final ci = pinned(
      '.github/actions/toolchain/action.yml',
      r'"flutter=([\d.]+)"',
    );

    expect(ci, isNotNull);
    expect(
      pinned('tool/linux/Dockerfile', r'ARG FLUTTER_VERSION=([\d.]+)'),
      ci,
    );
  });
}
