// Checks that R8 kept what the native artifacts asked it to keep.
//
//   flutter build apk --release
//   dart run tool/check_shrinking.dart

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';

import 'script_support.dart';

const String usageReport = 'build/app/outputs/mapping/release/usage.txt';

const String androidRoot = 'android';

const Set<String> ignoredDirectories = <String>{'.gradle', 'build'};

/// Their timestamps say when a build ran, not whether any R8 input changed.
const Set<String> generatedFiles = <String>{
  'GeneratedPluginRegistrant.java',
  'local.properties',
};

const Set<String> sourceExtensions = <String>{
  '.aar',
  '.java',
  '.kt',
  '.kts',
  '.pro',
  '.xml',
};

class KeepRule {
  const KeepRule(this.package, this.line);

  final String package;
  final String line;
}

class Artifact {
  const Artifact(this.path, this.rules, this.packages);

  final String path;
  final List<KeepRule> rules;

  final Set<String> packages;

  String get name => path.split(RegExp(r'[/\\]')).last;
}

void main(List<String> arguments) {
  if (arguments.isNotEmpty) {
    fail('Usage: dart run tool/check_shrinking.dart');
  }
  if (!File('pubspec.yaml').existsSync()) {
    fail('Run this from the project root.');
  }

  final List<Artifact> artifacts = _artifacts();
  if (artifacts.isEmpty) {
    fail(
      'No AAR under $androidRoot/ carries consumer rules. The native artifact '
      'is built by tool/build_engines.dart and is not in git.',
    );
  }

  final File report = File(usageReport);
  if (!report.existsSync()) {
    fail(
      '$usageReport is not there. R8 writes it while building a release:\n'
      '  flutter build apk --release',
    );
  }
  _checkFresh(report);

  final Set<String> removed = _removed(report);
  final List<String> complaints = <String>[];

  for (final Artifact artifact in artifacts) {
    for (final KeepRule rule in artifact.rules) {
      if (!artifact.packages.contains(rule.package)) {
        complaints.add(
          '${artifact.name}: `${rule.line}` names ${rule.package}, which has no '
          'classes in this artifact. R8 ignores a rule like that without saying '
          'so, and whatever it was meant to protect is shrunk away.',
        );
        continue;
      }
      final List<String> cut =
          removed
              .where((String entry) => entry.startsWith('${rule.package}.'))
              .toList()
            ..sort();
      if (cut.isEmpty) {
        final int kept = artifact.packages
            .where((String package) => package.startsWith(rule.package))
            .length;
        stdout.writeln(
          '${artifact.name}: ${rule.package} kept whole, $kept packages',
        );
        continue;
      }
      complaints.add(
        '${artifact.name}: R8 removed ${cut.length} entries under '
        '${rule.package}, which `${rule.line}` asked it to keep. '
        'First: ${cut.take(5).join(', ')}.',
      );
    }
  }

  if (complaints.isEmpty) {
    stdout.writeln('\nR8 kept every package the artifacts asked for.');
    return;
  }
  stderr.writeln('\n${complaints.join('\n\n')}');
  exit(1);
}

List<Artifact> _artifacts() {
  final List<Artifact> artifacts = <Artifact>[];
  for (final File file in _sources().where(
    (File file) => file.path.endsWith('.aar'),
  )) {
    final Archive aar = ZipDecoder().decodeBytes(file.readAsBytesSync());
    final ArchiveFile? rules = aar.findFile('proguard.txt');
    if (rules == null) continue;
    final List<KeepRule> keeps = _keepRules(
      utf8.decode(rules.readBytes() ?? const <int>[]),
    );
    if (keeps.isEmpty) continue;
    final ArchiveFile? classes = aar.findFile('classes.jar');
    if (classes == null) {
      fail('${file.path} carries consumer rules but no classes.jar.');
    }
    artifacts.add(
      Artifact(
        file.path,
        keeps,
        _packages(classes.readBytes() ?? const <int>[]),
      ),
    );
  }
  artifacts.sort((Artifact a, Artifact b) => a.path.compareTo(b.path));
  return artifacts;
}

final RegExp _keepPattern = RegExp(
  r'^-keep\s+class\s+([A-Za-z_$][\w.$]*)\.\*\*',
);

List<KeepRule> _keepRules(String rules) {
  final List<KeepRule> keeps = <KeepRule>[];
  for (final String line in rules.split('\n').map((String l) => l.trim())) {
    final RegExpMatch? match = _keepPattern.firstMatch(line);
    if (match != null) keeps.add(KeepRule(match[1]!, line));
  }
  return keeps;
}

/// Each package listed with everything it sits under: a rule keeps a subtree.
Set<String> _packages(List<int> jar) => ZipDecoder()
    .decodeBytes(jar)
    .files
    .where((ArchiveFile entry) => entry.name.endsWith('.class'))
    .where((ArchiveFile entry) => entry.name.contains('/'))
    .map(
      (ArchiveFile entry) => entry.name
          .substring(0, entry.name.lastIndexOf('/'))
          .replaceAll('/', '.'),
    )
    .expand(_ancestors)
    .toSet();

Iterable<String> _ancestors(String package) sync* {
  final List<String> parts = package.split('.');
  for (int length = parts.length; length > 0; length--) {
    yield parts.take(length).join('.');
  }
}

/// Members are indented under their class, so column zero is the whole answer.
Set<String> _removed(File report) => report
    .readAsLinesSync()
    .where((String line) => line.isNotEmpty && !line.startsWith(RegExp(r'\s')))
    .map(
      (String line) =>
          line.endsWith(':') ? line.substring(0, line.length - 1) : line,
    )
    .toSet();

void _checkFresh(File report) {
  final DateTime written = report.lastModifiedSync();
  final List<File> newer =
      _sources()
          .where((File file) => file.lastModifiedSync().isAfter(written))
          .toList()
        ..sort((File a, File b) => a.path.compareTo(b.path));
  if (newer.isEmpty) return;
  final String among = newer.length == 1
      ? ''
      : '${newer.length} inputs, among them ';
  fail(
    '$usageReport was written ${_stamp(written)}, before $among'
    '${newer.first.path} (${_stamp(newer.first.lastModifiedSync())}).\n'
    'It survives a failed build and reads like a fresh one, so it is not '
    'answered for. Build the release again:\n'
    '  flutter build apk --release',
  );
}

List<File> _sources() {
  final Directory root = Directory(androidRoot);
  if (!root.existsSync()) fail('$androidRoot/ is not there.');
  return root
      .listSync(recursive: true, followLinks: false)
      .whereType<File>()
      .where((File file) {
        final List<String> parts = file.path.split(RegExp(r'[/\\]'));
        return !parts.any(ignoredDirectories.contains) &&
            !generatedFiles.contains(parts.last);
      })
      .where(
        (File file) =>
            sourceExtensions.any((String suffix) => file.path.endsWith(suffix)),
      )
      .toList();
}

String _stamp(DateTime time) =>
    time.toIso8601String().substring(0, 19).replaceFirst('T', ' ');
