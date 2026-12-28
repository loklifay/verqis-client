import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/go_modules.dart';

void main() {
  test('every directory with Go tests is in one of the lists', () {
    final tracked = Process.runSync('git', ['ls-files', '*_test.go']);
    expect(tracked.exitCode, 0, reason: '${tracked.stderr}');
    final listed = {...testedModules, ...testedByGate};
    final found = <String>{
      for (final file in '${tracked.stdout}'.trim().split('\n'))
        listed.firstWhere(
          (module) => file.startsWith('$module/'),
          orElse: () => file,
        ),
    };

    expect(found, listed);
  });

  test('every module of the list has a go.mod', () {
    for (final module in testedModules) {
      expect(File('$module/go.mod').existsSync(), isTrue, reason: module);
    }
  });
}
