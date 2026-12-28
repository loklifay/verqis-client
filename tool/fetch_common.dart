// Download and digest checks shared by the `fetch_*` scripts.

import 'dart:io';

import 'package:cryptography/cryptography.dart';

import 'script_support.dart';
import 'windows_arch.dart';

final class FetchFailure implements Exception {
  const FetchFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Both architectures for `--all`, else the one [takeArch] reads.
(List<WindowsArch>, List<String>) takeArchitectures(List<String> arguments) {
  if (!arguments.contains('--all')) {
    final (arch, rest) = takeArch(arguments);
    return (<WindowsArch>[arch], rest);
  }
  if (arguments.contains('--arch')) fail('--all and --arch exclude each other');
  return (
    WindowsArch.values,
    <String>[
      for (final argument in arguments)
        if (argument != '--all') argument,
    ],
  );
}

/// Pass [httpClient] to reuse one connection across files, its opener closes it.
Future<List<int>> download(Uri uri, {HttpClient? httpClient}) async {
  final client = httpClient ?? HttpClient();
  try {
    final response = await (await client.getUrl(uri)).close();
    if (response.statusCode != HttpStatus.ok) {
      fail('$uri answered ${response.statusCode}');
    }
    final bytes = <int>[];
    await for (final chunk in response) {
      bytes.addAll(chunk);
    }
    return bytes;
  } finally {
    if (httpClient == null) client.close();
  }
}

Future<String> sha256Of(List<int> bytes) async =>
    (await Sha256().hash(bytes)).bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
