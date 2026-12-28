import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/xray_sources.dart';

void main() {
  group('the engine release', () {
    test('is the core the probe module requires', () {
      expect(
        File('server/xrayprobe/go.mod').readAsStringSync(),
        contains('github.com/xtls/xray-core $xrayCoreVersion'),
      );
    });

    test('is the core the contract loads the client documents into', () {
      expect(
        File('tool/xray_client_contract/go.mod').readAsStringSync(),
        contains('github.com/xtls/xray-core $xrayCoreVersion'),
      );
    });
  });

  group('the server release', () {
    test('is the core the contract loads the server documents into', () {
      expect(
        File('tool/xray_server_contract/go.mod').readAsStringSync(),
        contains('github.com/xtls/xray-core $xrayServerCoreVersion'),
      );
    });

    test('is the one the container installs', () {
      expect(
        File(containerDockerfile).readAsStringSync(),
        contains('ARG XRAY_RELEASE="$xrayServerRelease"'),
      );
    });
  });
}
