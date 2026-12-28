// Checks that every build_runner output is what its source generates now.
//
//   dart run tool/check_codegen.dart

import 'dart:io';

import 'script_support.dart';

const List<String> _roots = <String>[
  'lib',
  'bin',
  'test',
  'tool',
  'integration_test',
  'test_live',
];

const List<String> _alongside = <String>[
  'pubspec.yaml',
  'pubspec.lock',
  'analysis_options.yaml',
  'build.yaml',
  'packages',
];

const String _suffix = '.g.dart';

typedef Outputs = Map<String, List<int>>;

typedef Drift = ({
  List<String> stale,
  List<String> created,
  List<String> removed,
});

Outputs snapshotOutputs(Directory root) {
  final outputs = <String, List<int>>{};
  for (final name in _roots) {
    final directory = Directory('${root.path}/$name');
    if (!directory.existsSync()) continue;
    for (final entity in directory.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith(_suffix)) continue;
      final relative = entity.path
          .substring(root.path.length + 1)
          .replaceAll(r'\', '/');
      outputs[relative] = entity.readAsBytesSync();
    }
  }
  return outputs;
}

bool _same(List<int> one, List<int> other) {
  if (one.length != other.length) return false;
  for (var index = 0; index < one.length; index++) {
    if (one[index] != other[index]) return false;
  }
  return true;
}

Drift compareOutputs(Outputs before, Outputs after) {
  return (
    stale: [
      for (final MapEntry(key: path, value: was) in before.entries)
        if (after[path] case final now? when !_same(was, now)) path,
    ]..sort(),
    created: [
      for (final path in after.keys)
        if (!before.containsKey(path)) path,
    ]..sort(),
    removed: [
      for (final path in before.keys)
        if (!after.containsKey(path)) path,
    ]..sort(),
  );
}

String sourceOf(String output) =>
    '${output.substring(0, output.length - _suffix.length)}.dart';

/// A path git lists that the tree no longer has is skipped.
void copyFiles(Directory from, Directory into, Iterable<String> paths) {
  for (final path in paths) {
    final source = File('${from.path}/$path');
    if (!source.existsSync()) continue;
    File('${into.path}/$path').parent.createSync(recursive: true);
    source.copySync('${into.path}/$path');
  }
}

List<String> describe(Drift drift) => [
  for (final path in drift.stale)
    '$path: stale, regenerate from ${sourceOf(path)}',
  for (final path in drift.created)
    '$path: missing, generate from ${sourceOf(path)}',
  for (final path in drift.removed)
    '$path: orphaned, nothing in ${sourceOf(path)} asks for it',
];

Future<void> main(List<String> arguments) async {
  if (arguments.isNotEmpty) {
    stderr.writeln('usage: dart run tool/check_codegen.dart');
    exit(2);
  }
  final root = Directory.current;
  final listed = await Process.run('git', <String>[
    'ls-files',
    '--cached',
    '--others',
    '--exclude-standard',
    '-z',
    '--',
    ..._roots,
    ..._alongside,
  ]);
  if (listed.exitCode != 0) {
    stderr.write(listed.stderr);
    exit(1);
  }
  await withScratch('verqis-codegen-', (copy) async {
    copyFiles(
      root,
      copy,
      '${listed.stdout}'.split('\x00').where((path) => path.isNotEmpty),
    );
    final before = snapshotOutputs(root);
    final generated = await _generate(copy);
    final drift = compareOutputs(before, snapshotOutputs(copy));

    if (generated.exitCode != 0) {
      throw ScriptFailure(
        '${generated.stdout}${generated.stderr}build_runner failed.',
      );
    }
    final findings = describe(drift);
    if (findings.isEmpty) {
      stdout.writeln('${before.length} generated files match their sources.');
      return;
    }
    findings.forEach(stdout.writeln);
    throw const ScriptFailure(
      'Run `dart run build_runner build --delete-conflicting-outputs`.',
    );
  });
}

/// Offline: the tree under check has resolved the same lock already.
Future<ProcessResult> _generate(Directory copy) async {
  final resolved = await Process.run(
    'flutter',
    <String>['pub', 'get', '--offline'],
    workingDirectory: copy.path,
    runInShell: true,
  );
  if (resolved.exitCode != 0) return resolved;
  return Process.run(
    'dart',
    <String>['run', 'build_runner', 'build', '--delete-conflicting-outputs'],
    workingDirectory: copy.path,
    runInShell: true,
  );
}
