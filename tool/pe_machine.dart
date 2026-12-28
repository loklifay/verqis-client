// Fails when a portable archive carries a binary of another architecture.
//
//   dart run tool/pe_machine.dart [--arch x64|arm64] <archive.zip>

import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'build_installer.dart' show requiredFiles, serviceFiles;
import 'script_support.dart';
import 'windows_arch.dart';

/// The `Machine` of a PE image's header, null for any other file.
int? peMachine(Uint8List bytes) {
  const headerOffset = 0x3c;
  if (bytes.length < headerOffset + 4) return null;
  final data = ByteData.sublistView(bytes);
  if (data.getUint16(0) != 0x4d5a) return null;
  final header = data.getUint32(headerOffset, Endian.little);
  if (header + 6 > bytes.length || data.getUint32(header) != 0x50450000) {
    return null;
  }
  return data.getUint16(header + 4, Endian.little);
}

/// Windows on arm64 also runs an x64 [interface], though not an x64 service or
/// driver.
List<String> machineComplaints(
  Map<String, int?> machines,
  WindowsArch arch, {
  WindowsArch? interface,
}) => <String>[
  for (final name in <String>[
    ...requiredFiles(interface ?? arch),
    ...serviceFiles,
  ])
    if (!machines.containsKey(name))
      '$name is missing'
    else if (machines[name] == null &&
        RegExp(r'\.(exe|dll|sys)$').hasMatch(name))
      '$name is not a Windows binary',
  for (final MapEntry(key: name, value: machine) in machines.entries)
    if (machine != null)
      if (serviceFiles.contains(name) ? arch : interface ?? arch
          case final expected when machine != expected.machine)
        '$name is built for ${_named(machine)}, not ${expected.name}',
];

String _named(int machine) =>
    WindowsArch.values
        .where((arch) => arch.machine == machine)
        .firstOrNull
        ?.name ??
    '0x${machine.toRadixString(16)}';

void main(List<String> given) {
  final (arch, arguments) = takeArch(given);
  if (arguments.length != 1) {
    fail(
      'Usage: dart run tool/pe_machine.dart [--arch x64|arm64] <archive.zip>',
      64,
    );
  }
  final archive = ZipDecoder().decodeBytes(
    File(arguments.single).readAsBytesSync(),
  );
  final machines = <String, int?>{
    for (final entry in archive)
      if (entry.isFile)
        entry.name: peMachine(entry.readBytes() ?? Uint8List(0)),
  };
  final complaints = machineComplaints(machines, arch);
  if (complaints.isNotEmpty) {
    fail('${arguments.single}:\n  ${complaints.join('\n  ')}');
  }
  final binaries = machines.values.nonNulls.length;
  stdout.writeln('${arguments.single}: $binaries binaries, all ${arch.name}.');
}
