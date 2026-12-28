import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/build_installer.dart' show requiredFiles, serviceFiles;
import '../../tool/pe_machine.dart';
import '../../tool/windows_arch.dart';

void main() {
  Uint8List image(int machine) {
    final data = ByteData(0x90)
      ..setUint16(0, 0x4d5a)
      ..setUint32(0x3c, 0x80, Endian.little)
      ..setUint32(0x80, 0x50450000)
      ..setUint16(0x84, machine, Endian.little);
    return data.buffer.asUint8List();
  }

  test('a binary names its machine and other files name none', () {
    expect(peMachine(image(0xaa64)), WindowsArch.arm64.machine);
    expect(peMachine(image(0x8664)), WindowsArch.x64.machine);
    expect(peMachine(Uint8List(0)), isNull);
    expect(peMachine(Uint8List(0x90)), isNull);
    expect(peMachine(Uint8List.sublistView(image(0x8664), 0, 0x82)), isNull);
  });

  group('a bundle', () {
    Map<String, int?> bundle({
      required WindowsArch interface,
      required WindowsArch service,
    }) => <String, int?>{
      for (final name in requiredFiles(interface)) name: interface.machine,
      for (final name in serviceFiles)
        name: name.endsWith('.cat') || name.endsWith('.inf')
            ? null
            : service.machine,
      'data/app.so': null,
    };

    final native = bundle(
      interface: WindowsArch.arm64,
      service: WindowsArch.arm64,
    );
    final emulated = bundle(
      interface: WindowsArch.x64,
      service: WindowsArch.arm64,
    );

    test('of one architecture throughout is accepted', () {
      expect(machineComplaints(native, WindowsArch.arm64), isEmpty);
      expect(
        machineComplaints(
          bundle(interface: WindowsArch.x64, service: WindowsArch.x64),
          WindowsArch.x64,
        ),
        isEmpty,
      );
    });

    test('with an emulated interface passes only where that is allowed', () {
      expect(
        machineComplaints(
          emulated,
          WindowsArch.arm64,
          interface: WindowsArch.x64,
        ),
        isEmpty,
      );
      expect(
        machineComplaints(emulated, WindowsArch.arm64),
        contains('verqis_client.exe is built for x64, not arm64'),
      );
    });

    test('with a service or a driver of another machine is refused', () {
      for (final name in [
        'verqis-service.exe',
        'wintun.dll',
        'mullvad-split-tunnel.sys',
      ]) {
        expect(
          machineComplaints(
            {...emulated, name: WindowsArch.x64.machine},
            WindowsArch.arm64,
            interface: WindowsArch.x64,
          ),
          ['$name is built for x64, not arm64'],
        );
      }
    });

    test('an extra library of another machine is refused', () {
      expect(
        machineComplaints({...native, 'plugin.dll': 0x14c}, WindowsArch.arm64),
        ['plugin.dll is built for 0x14c, not arm64'],
      );
    });

    test('that is empty or carries no binary under a name is refused', () {
      expect(
        machineComplaints(const {}, WindowsArch.arm64),
        hasLength(
          requiredFiles(WindowsArch.arm64).length + serviceFiles.length,
        ),
      );
      expect(
        machineComplaints({...native, 'wintun.dll': null}, WindowsArch.arm64),
        ['wintun.dll is not a Windows binary'],
      );
    });
  });
}
