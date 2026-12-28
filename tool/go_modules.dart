// Vets and tests the Go modules of this repository that nothing else tests.
//
//   dart tool/go_modules.dart [<module>...]

import 'dart:io';

import 'script_support.dart';

const List<String> testedModules = <String>[
  'android/awgrouter',
  'android/enginecommon',
  'server/dpi',
  'server/dpiprobe',
  'server/netkit',
  'server/portmap',
  'server/pqpsk',
  'server/wgextras',
  'server/xrayprobe',
];

const Set<String> testedByGate = <String>{
  'tool/awg_engine',
  'tool/xray_client_contract',
  'tool/xray_core',
  'tool/xray_dns',
  'tool/xray_names',
  'tool/xray_server_contract',
  'tool/xray_wrapper',
};

const List<List<String>> checks = <List<String>>[
  <String>['vet', './...'],
  <String>[...goTest, './...'],
];

Future<void> main(List<String> arguments) async {
  final unknown = arguments.where((name) => !testedModules.contains(name));
  if (unknown.isNotEmpty) {
    fail(
      'No module ${unknown.join(', ')}. Modules: ${testedModules.join(', ')}',
      64,
    );
  }
  final modules = arguments.isEmpty ? testedModules : arguments;
  final failed = <String>[];
  for (final module in modules) {
    for (final check in checks) {
      final clock = Stopwatch()..start();
      stdout.writeln('→ $module: go ${check.join(' ')}');
      final process = await Process.start(
        'go',
        check,
        workingDirectory: module,
        mode: ProcessStartMode.inheritStdio,
      );
      if (await process.exitCode != 0) failed.add('$module: go ${check.first}');
      stdout.writeln('  ${clock.elapsed.inSeconds} s');
    }
  }
  if (failed.isNotEmpty) fail('Failed:\n  ${failed.join('\n  ')}');
  stdout.writeln('${modules.length} modules passed.');
}
