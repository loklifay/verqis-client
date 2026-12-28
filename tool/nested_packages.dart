// Resolves a package under `packages/` to the versions the app links, so its
// tests run over the same code.
//
//   dart tool/nested_packages.dart <package directory>

import 'dart:convert';
import 'dart:io';

import 'script_support.dart';

final RegExp _lockedName = RegExp(r'^  (\w+):$');
final RegExp _lockedVersion = RegExp(r'^    version: "(.+)"$');

Map<String, String> lockedVersions(String lock) {
  final versions = <String, String>{};
  String? name;
  for (final line in const LineSplitter().convert(lock)) {
    if (_lockedName.firstMatch(line)?[1] case final found?) name = found;
    if (_lockedVersion.firstMatch(line)?[1] case final version?) {
      if (name != null) versions[name] = version;
    }
  }
  return versions;
}

/// The packages only its tests need may differ from the app's.
Map<String, String> runtimeVersions(String graph) {
  final packages = <String, Map<String, Object?>>{};
  final pending = <String>[];
  if (jsonDecode(graph) case {
    'roots': final List<Object?> roots,
    'packages': final List<Object?> listed,
  }) {
    pending.addAll(roots.whereType<String>());
    for (final entry in listed.whereType<Map<String, Object?>>()) {
      if (entry['name'] case final String name) packages[name] = entry;
    }
  }
  final roots = pending.toSet();
  final versions = <String, String>{};
  while (pending.isNotEmpty) {
    final name = pending.removeLast();
    if (versions.containsKey(name)) continue;
    if (packages[name] case {
      'version': final String version,
      'dependencies': final List<Object?> dependencies,
    }) {
      versions[name] = version;
      pending.addAll(dependencies.whereType<String>());
    } else {
      throw FormatException('package_graph.json does not describe $name');
    }
  }
  return versions..removeWhere((name, _) => roots.contains(name));
}

List<String> divergence(Map<String, String> app, Map<String, String> nested) =>
    <String>[
      for (final MapEntry(key: name, value: version) in nested.entries)
        if (app[name] != version)
          '$name: $version here, ${app[name] ?? 'nothing'} in the app',
    ]..sort();

Future<void> main(List<String> arguments) async {
  if (arguments.length != 1) {
    fail('Usage: dart tool/nested_packages.dart <package directory>', 2);
  }
  final package = arguments.single;
  final lock = File('pubspec.lock').readAsStringSync();
  // Pub keeps every locked version the package's own constraints allow.
  File('$package/pubspec.lock').writeAsStringSync(lock);
  final resolved = await Process.run(
    'dart',
    <String>['pub', 'get'],
    workingDirectory: package,
    runInShell: true,
  );
  if (resolved.exitCode != 0) {
    fail('${resolved.stdout}${resolved.stderr}', resolved.exitCode);
  }
  final versions = runtimeVersions(
    File('$package/.dart_tool/package_graph.json').readAsStringSync(),
  );
  final diverged = divergence(lockedVersions(lock), versions);
  if (diverged.isNotEmpty) {
    fail(
      '$package cannot run on the versions of the app:\n'
      '${diverged.join('\n')}',
    );
  }
  stdout.writeln(
    '$package runs on the ${versions.length} versions of the app.',
  );
}
