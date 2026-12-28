// Checks that the library Kotlin loads is the one the engines artifact
// carries.
//
//   dart run tool/build_engines.dart
//   dart run tool/check_native_library.dart

import 'dart:io';

import 'package:archive/archive.dart';

import 'build_engines.dart' show enginesArtifact;
import 'gomobile_artifact.dart' show abiByTarget;

const String loaderPath = 'android/utils/src/main/kotlin/EngineLibrary.kt';

void main(List<String> arguments) {
  if (arguments.isNotEmpty) {
    stderr.writeln('Usage: dart run tool/check_native_library.dart');
    exit(1);
  }
  final File artifact = File(enginesArtifact);
  if (!artifact.existsSync()) {
    stderr.writeln(
      '$enginesArtifact does not exist. Run: dart run tool/build_engines.dart',
    );
    exit(1);
  }

  final String? library = loadedLibrary(File(loaderPath).readAsStringSync());
  if (library == null) {
    stderr.writeln(
      '$loaderPath names no library in `const val ENGINES = "…"`, so there is '
      'nothing to check it against.',
    );
    exit(1);
  }
  final List<String> complaints = libraryComplaints(
    library,
    librariesByAbi(ZipDecoder().decodeBytes(artifact.readAsBytesSync())),
  );
  if (complaints.isEmpty) {
    stdout.writeln('$enginesArtifact carries lib$library.so for every ABI.');
    return;
  }
  stderr.writeln(complaints.join('\n'));
  exit(1);
}

/// Null when the constant is gone, which fails rather than passes.
String? loadedLibrary(String loaderSource) =>
    RegExp(r'const\s+val\s+ENGINES\s*=\s*"([^"]+)"')
        .firstMatch(loaderSource)
        ?.group(1);

Map<String, Set<String>> librariesByAbi(Archive aar) {
  final Map<String, Set<String>> libraries = <String, Set<String>>{};
  for (final ArchiveFile file in aar.files) {
    if (file.name.split('/')
        case <String>['jni', final String abi, final String fileName]
        when fileName.startsWith('lib') && fileName.endsWith('.so')) {
      libraries
          .putIfAbsent(abi, () => <String>{})
          .add(
            fileName.substring('lib'.length, fileName.length - '.so'.length),
          );
    }
  }
  return libraries;
}

List<String> libraryComplaints(
  String library,
  Map<String, Set<String>> libraries,
) {
  final Iterable<String> bound = abiByTarget.values;
  return <String>[
    for (final String abi in bound)
      if (!(libraries[abi]?.contains(library) ?? false))
        '$loaderPath loads lib$library.so, and jni/$abi/ of $enginesArtifact '
            'carries ${_named(libraries[abi])}.',
    for (final MapEntry(key: abi, value: names) in libraries.entries)
      for (final String name in names)
        if (!bound.contains(abi) ||
            (name != library && names.contains(library)))
          '$enginesArtifact carries jni/$abi/lib$name.so, which nothing loads.',
  ];
}

String _named(Set<String>? names) => names == null
    ? 'no library'
    : names.map((String name) => 'lib$name.so').join(', ');
