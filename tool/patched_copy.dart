// A copy of someone else's module with something taken out, since the module
// cache is read-only.

import 'dart:io';

import 'script_support.dart';

/// [revision] is bumped when the output changes. [forbidden] must be gone from
/// the whole copy.
Future<String> prepareCopy({
  required String go,
  required Directory workspace,
  required String name,
  required Directory copy,
  required String revision,
  required Future<void> Function(Directory) patch,
  required List<String> forbidden,
  List<String> requirements = const <String>[],
  Map<String, String>? environment,
}) async {
  final String version = await moduleVersion(go, workspace, name, environment);
  final String upstream = await moduleDirectory(
    go,
    workspace,
    name,
    environment,
  );
  final File marker = File('${copy.path}/.patched-from');
  final String provenance = <String>[
    '$name@$version patch $revision',
    ...requirements,
  ].join(' ');

  if (marker.existsSync() && marker.readAsStringSync() == provenance) {
    stdout.writeln('Reusing the patched copy in ${copy.path}');
    return copy.absolute.path;
  }

  if (copy.existsSync()) copy.deleteSync(recursive: true);
  stdout.writeln('Copying $name $version out of the module cache');
  copyTree(Directory(upstream), copy);
  await patch(copy);
  for (final String gone in forbidden) {
    _assertClean(copy, gone);
  }
  marker.writeAsStringSync(provenance);
  return copy.absolute.path;
}

/// Named so a version bump cannot reuse the previous version's copy.
Future<Directory> copyDirectory(
  String go,
  Directory workspace,
  String name,
  String workRoot,
  String prefix,
  Map<String, String>? environment,
) async => Directory(
  '$workRoot/$prefix-${await moduleVersion(go, workspace, name, environment)}',
);

void dropLine(File file, String contains, String what) {
  if (!file.existsSync()) {
    fail('${file.path} is missing; the layout of $what changed.');
  }
  final List<String> lines = file.readAsLinesSync();
  final int at = lines.indexWhere((String line) => line.contains(contains));
  if (at < 0) {
    fail('${file.path} no longer has $contains.');
  }
  lines.removeAt(at);
  file.writeAsStringSync('${lines.join('\n')}\n');
}

void replaceOnce(File file, String before, String after, String what) {
  if (!file.existsSync()) {
    fail('${file.path} is missing; the layout of $what changed.');
  }
  final String text = file.readAsStringSync();
  final int found = before.allMatches(text).length;
  if (found != 1) {
    fail(
      '${file.path}: found what this patch replaces $found times, expected '
      'once. Read the file before raising $what.',
    );
  }
  file.writeAsStringSync(text.replaceFirst(before, after));
}

/// An import elsewhere would bring it back unnoticed.
void _assertClean(Directory copy, String forbidden) {
  for (final FileSystemEntity entity in copy.listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.go')) continue;
    if (entity.readAsStringSync().contains(forbidden)) {
      fail('${entity.path} still names $forbidden.');
    }
  }
}

void copyTree(Directory from, Directory to) {
  to.createSync(recursive: true);
  for (final FileSystemEntity entity in from.listSync(recursive: true)) {
    final String relative = entity.path.substring(from.path.length + 1);
    if (entity is Directory) {
      Directory('${to.path}/$relative').createSync(recursive: true);
    } else if (entity is File) {
      // Written, not copied: a copy keeps the cache's read-only bit.
      final File target = File('${to.path}/$relative');
      target.parent.createSync(recursive: true);
      target.writeAsBytesSync(entity.readAsBytesSync());
    }
  }
}

Future<String> moduleDirectory(
  String go,
  Directory workspace,
  String name,
  Map<String, String>? environment, {
  List<String> modArguments = const <String>[],
}) => _moduleField(go, workspace, name, '{{.Dir}}', environment, modArguments);

Future<String> moduleVersion(
  String go,
  Directory workspace,
  String name,
  Map<String, String>? environment,
) => _moduleField(
  go,
  workspace,
  name,
  '{{.Version}}',
  environment,
  const <String>[],
);

Future<String> _moduleField(
  String go,
  Directory workspace,
  String name,
  String format,
  Map<String, String>? environment,
  List<String> modArguments,
) async {
  final ProcessResult result = await Process.run(
    go,
    <String>['list', ...modArguments, '-m', '-f', format, name],
    workingDirectory: workspace.path,
    environment: environment,
  );
  final String value = (result.stdout as String).trim();
  if (result.exitCode != 0 || value.isEmpty) {
    fail('go list -m $name failed:\n${result.stderr}');
  }
  return value;
}

Future<void> runGo(
  String go,
  List<String> arguments,
  Directory workspace,
  Map<String, String>? environment,
) async {
  final ProcessResult result = await Process.run(
    go,
    arguments,
    workingDirectory: workspace.path,
    environment: environment,
  );
  if (result.exitCode != 0) {
    fail('go ${arguments.join(' ')} failed:\n${result.stderr}');
  }
}
