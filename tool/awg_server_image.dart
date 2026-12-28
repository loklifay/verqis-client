// The build context of the AmneziaWG server image as the app uploads it: the
// compiled Dockerfile and the patched engine files under `src/`.
//
//   dart run tool/awg_server_image.dart --out <directory>

import 'dart:io';

import 'package:verqis_client/data/install/awg_source_image.dart';

import 'script_support.dart';

const String awgServerDockerfile = 'assets/server_scripts/awg/Dockerfile';

/// Writes the context into [out], emptied first.
void writeAwgServerImage(Directory out, {String root = '.'}) {
  if (out.existsSync()) out.deleteSync(recursive: true);
  out.createSync(recursive: true);
  final String pulled = File('$root/$awgServerDockerfile').readAsStringSync();
  File('${out.path}/Dockerfile')
      .writeAsStringSync(compiledAwgDockerfile(pulled));
  for (final String name in awgEngineServerSources) {
    File('$root/$awgEngineServerRoot/$name').copySync(
      (File('${out.path}/src/$name')..parent.createSync(recursive: true)).path,
    );
  }
}

void main(List<String> arguments) {
  final int at = arguments.indexOf('--out');
  if (at < 0 || at + 1 >= arguments.length) {
    fail('usage: dart run tool/awg_server_image.dart --out <directory>', 2);
  }
  final Directory out = Directory(arguments[at + 1]);
  writeAwgServerImage(out);
  stdout.writeln(
    'Wrote the AmneziaWG server image context, engine $awgGoTag patch '
    '$awgEnginePatchRevision, to ${out.path}',
  );
}
