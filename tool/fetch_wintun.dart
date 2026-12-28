// Fetches the wintun driver the desktop tunnel runs on.
//
//   dart run tool/fetch_wintun.dart [--arch x64|arm64 | --all] [version]

import 'dart:io';

import 'package:archive/archive.dart';

import 'fetch_common.dart';
import 'windows_arch.dart';
import 'script_support.dart';

const String defaultVersion = '0.14.1';

/// SHA-256 of `wintun-0.14.1.zip` as published on wintun.net.
const Map<String, String> digests = <String, String>{
  '0.14.1': '07c256185d6ee3652e09fa55c0b673e2624b565e02c4b9091c79ca7d2f24ef51',
};

Future<void> main(List<String> given) async {
  final (architectures, arguments) = takeArchitectures(given);
  if (arguments.length > 1) {
    fail(
      'Usage: dart run tool/fetch_wintun.dart [--arch x64|arm64 | --all] '
      '[version]',
    );
  }
  if (!File('pubspec.yaml').existsSync()) {
    fail('Run this from the project root.');
  }

  final version = arguments.isEmpty ? defaultVersion : arguments.single;
  final expected = digests[version];
  if (expected == null) {
    fail(
      'No known digest for wintun $version. Add it to tool/fetch_wintun.dart '
      'after checking it against wintun.net.',
    );
  }

  try {
    await fetchWintun(
      architectures,
      from: Uri.https('www.wintun.net', '/builds/wintun-$version.zip'),
      digest: expected,
    );
  } on FetchFailure catch (failure) {
    fail(failure.message);
  }
}

Future<void> fetchWintun(
  List<WindowsArch> architectures, {
  required Uri from,
  required String digest,
  String Function(WindowsArch arch) into = _serviceBin,
}) async {
  stdout.writeln('Downloading $from');
  final bytes = await download(from);
  final actual = await sha256Of(bytes);
  if (actual != digest) {
    throw FetchFailure(
      'The archive hashes to $actual, not $digest. Nothing was written.',
    );
  }

  final archive = ZipDecoder().decodeBytes(bytes);
  final libraries = <WindowsArch, List<int>>{};
  for (final arch in architectures) {
    final path = 'wintun/bin/${arch.go}/wintun.dll';
    final library = archive.findFile(path)?.readBytes();
    if (library == null) throw FetchFailure('The archive has no $path');
    libraries[arch] = library;
  }

  for (final MapEntry(key: arch, value: library) in libraries.entries) {
    final file = File('${into(arch)}/wintun.dll');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(library, flush: true);
    stdout.writeln('${file.path} — ${library.length} bytes, sha256 ok');
  }
}

String _serviceBin(WindowsArch arch) => arch.serviceBin;
