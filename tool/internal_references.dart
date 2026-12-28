// Code that names an ADR or a page of the documentation, which are not
// published: the reasoning goes in the comment itself.
//
//   dart run tool/internal_references.dart [<checkout> ...]

import 'dart:io';

import 'script_support.dart';

const Set<String> allowed = <String>{
  'tool/internal_references.dart',
  'test/tool/internal_references_test.dart',
};

final RegExp _adr = RegExp(r'\bADR[-‑]?\d{3}\b');
final RegExp _page = RegExp(r'(?<![\w/.-])(?:\.\./)?docs/[\w./-]*\.md\b');

List<String> internalReferences(String text) {
  if (!text.contains('ADR') && !text.contains('docs/')) return const <String>[];
  return <String>[
    for (final (index, line) in text.split('\n').indexed)
      if (_adr.hasMatch(line) || _page.hasMatch(line))
        '${index + 1}: ${line.trim()}',
  ];
}

Future<void> main(List<String> arguments) async {
  final List<String> checkouts = arguments.isEmpty ? <String>['.'] : arguments;
  final List<String> found = <String>[];
  for (final String checkout in checkouts) {
    final ProcessResult listed = await Process.run('git', <String>[
      'ls-files',
      '-z',
    ], workingDirectory: checkout);
    if (listed.exitCode != 0) {
      fail('git ls-files failed in $checkout: ${listed.stderr}');
    }
    for (final String path in '${listed.stdout}'.split('\x00')) {
      if (path.isEmpty || allowed.contains(path)) continue;
      final File file = File('$checkout/$path');
      if (!file.existsSync()) continue;
      final String text;
      try {
        text = file.readAsStringSync();
      } on FileSystemException {
        continue;
      } on FormatException {
        continue;
      }
      for (final String hit in internalReferences(text)) {
        found.add('$checkout/$path:$hit');
      }
    }
  }
  if (found.isEmpty) return;
  stderr
    ..writeln('Unpublished ADRs or documentation pages named in code:')
    ..writeAll(found.map((hit) => '  $hit'), '\n')
    ..writeln();
  exitCode = 1;
}
