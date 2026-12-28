import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `awg_engine` is the engine's own code and tests its own bind.
const List<String> _roots = <String>[
  'android/awgrouter',
  'server/dpi',
  'server/dpiprobe',
  'server/netkit',
  'server/portmap',
  'server/pqpsk',
  'server/wgextras',
  'server/xrayprobe',
];

final RegExp _everyInterface = RegExp(r'\bNew(Default|WinRing)Bind\(');

void main() {
  // The Windows firewall prompts for each new listening binary `go test` builds.
  test('no Go test opens the default bind of the engine', () {
    final found = [
      for (final root in _roots)
        for (final file in Directory(root).listSync(recursive: true))
          if (file is File && file.path.endsWith('_test.go'))
            for (final (index, line) in file.readAsLinesSync().indexed)
              if (_everyInterface.hasMatch(line))
                '${file.path.replaceAll(r'\', '/')}:${index + 1}',
    ];

    expect(found, isEmpty, reason: 'Take loopbind.New() instead');
  });
}
