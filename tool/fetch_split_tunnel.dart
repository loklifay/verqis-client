// Fetches the split tunnel driver the desktop routes applications with.
//
//   dart run tool/fetch_split_tunnel.dart [--arch x64|arm64 | --all] [version]

import 'dart:io';

import 'fetch_common.dart';
import 'windows_arch.dart';
import 'script_support.dart';

const String defaultVersion = '1.2.5.0';

/// The commit upstream's `recipes/win-split-tunnel/conanfile.py` pins.
const String commit = 'ff0e3746c89a04314377cffeb52faaa976413a69';

/// From the upstream recipe, without the `.pdb` debug symbols.
const Map<String, Map<WindowsArch, Map<String, String>>>
digests = <String, Map<WindowsArch, Map<String, String>>>{
  '1.2.5.0': <WindowsArch, Map<String, String>>{
    WindowsArch.x64: <String, String>{
      'mullvad-split-tunnel.sys':
          '4056b22d08115c1a83bc2cafa17de0bb17db3705eac382de77fd7935eeff7edb',
      'mullvad-split-tunnel.cat':
          '9bbd10b95a2cf2226b266a52077300c280f7782def69ebbeb892bb60505d9a5f',
      'mullvad-split-tunnel.inf':
          '4ec3c2bdefc2a1df9e4e19cd4301b5774624ea07e61add588067b16f8925f5d7',
    },
    WindowsArch.arm64: <String, String>{
      'mullvad-split-tunnel.sys':
          'dd5befd1537e6f1e90fe2a0139c8d91deda41faaef84a234b780ffc49037b9be',
      'mullvad-split-tunnel.cat':
          'd6c27e43b6aaca989d59ca63c5b53f1876d3dbe9a189d654ee0f49c5b37b8a44',
      'mullvad-split-tunnel.inf':
          'acd2e65ea51ad2c76725c3a8f3afd65f0e5b2a7e1c5410371db67a3fb0f3cb72',
    },
  },
};

Future<void> main(List<String> given) async {
  final (architectures, arguments) = takeArchitectures(given);
  if (arguments.length > 1) {
    fail(
      'Usage: dart run tool/fetch_split_tunnel.dart '
      '[--arch x64|arm64 | --all] [version]',
    );
  }
  if (!File('pubspec.yaml').existsSync()) {
    fail('Run this from the project root.');
  }

  final version = arguments.isEmpty ? defaultVersion : arguments.single;
  final known = digests[version];
  if (known == null) {
    fail(
      'No known digests for win-split-tunnel $version. Add them to '
      'tool/fetch_split_tunnel.dart after checking them against the upstream '
      'recipe.',
    );
  }

  try {
    await fetchSplitTunnel(
      <WindowsArch, Map<String, String>>{
        for (final arch in architectures) arch: ?known[arch],
      },
      from: Uri.https(
        'raw.githubusercontent.com',
        '/mullvad/mullvadvpn-app-binaries/$commit/',
      ),
    );
  } on FetchFailure catch (failure) {
    fail(failure.message);
  }

  stdout.writeln(
    'GPL-3.0 and MPL-2.0. See THIRD_PARTY_LICENSES.md before shipping this.',
  );
}

/// A driver beside the catalogue of another version does not load.
Future<void> fetchSplitTunnel(
  Map<WindowsArch, Map<String, String>> expected, {
  required Uri from,
  String Function(WindowsArch arch) into = _serviceBin,
}) async {
  final fetched = <File, List<int>>{};
  final client = HttpClient();
  try {
    for (final MapEntry(key: arch, value: files) in expected.entries) {
      for (final MapEntry(key: name, value: digest) in files.entries) {
        final uri = from.resolve('${arch.mullvad}/split-tunnel/$name');
        stdout.writeln('Downloading $uri');
        final bytes = await download(uri, httpClient: client);
        final actual = await sha256Of(bytes);
        if (actual != digest) {
          throw FetchFailure(
            '$name of ${arch.name} hashes to $actual, not $digest. '
            'Nothing was written.',
          );
        }
        fetched[File('${into(arch)}/$name')] = bytes;
      }
    }
  } finally {
    client.close();
  }

  for (final MapEntry(key: file, value: bytes) in fetched.entries) {
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
    stdout.writeln('${file.path} — ${bytes.length} bytes, sha256 ok');
  }
}

String _serviceBin(WindowsArch arch) => arch.serviceBin;
