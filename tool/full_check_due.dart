// Whether the nightly run owes a commit the full check.
//
//   dart tool/full_check_due.dart <owner/name> <commit>

import 'dart:convert';
import 'dart:io';

import 'script_support.dart';

const List<String> workflows = <String>['nightly.yml', 'full.yml'];

const String gateJob = 'gate';

/// A second run tells a flaky failure from a broken commit, a third only costs.
const int attemptLimit = 2;

enum FullCheck { due, passed, givenUp }

/// A timed out job is reported as cancelled.
FullCheck fullCheckAfter(Iterable<String> conclusions) {
  final ran = conclusions.where((conclusion) => conclusion != 'skipped');
  if (ran.contains('success')) return FullCheck.passed;
  return ran.length < attemptLimit ? FullCheck.due : FullCheck.givenUp;
}

List<String> gateConclusions(Object? answer) => <String>[
  for (final job in _listed(answer, 'jobs'))
    if (job
        case {'name': final String name, 'conclusion': final String conclusion}
        when name.split(' / ').last == gateJob)
      conclusion,
];

List<int> runIds(Object? answer) => <int>[
  for (final run in _listed(answer, 'workflow_runs'))
    if (run case {'id': final int id}) id,
];

List<Object?> _listed(Object? answer, String key) {
  final listed = answer is Map<String, Object?> ? answer[key] : null;
  if (listed is List<Object?>) return listed;
  throw FormatException('GitHub answered without $key');
}

Future<void> main(List<String> arguments) async {
  if (arguments.length != 2) {
    fail('Usage: dart tool/full_check_due.dart <owner/name> <commit>', 64);
  }
  final [repository, commit] = arguments;
  final conclusions = <String>[];
  try {
    for (final workflow in workflows) {
      final runs = await _ask(
        'repos/$repository/actions/workflows/$workflow/runs'
        '?head_sha=$commit&per_page=100',
      );
      for (final id in runIds(runs)) {
        conclusions.addAll(
          gateConclusions(
            await _ask(
              'repos/$repository/actions/runs/$id/jobs?filter=all&per_page=100',
            ),
          ),
        );
      }
    }
  } on Exception catch (error) {
    // An unknown past is no reason to leave the commit unchecked.
    stderr.writeln('::warning::The earlier runs could not be read: $error');
    conclusions.clear();
  }

  final verdict = fullCheckAfter(conclusions);
  stderr.writeln('$commit: ${verdict.name}, earlier gates: $conclusions');
  stdout.writeln('due=${verdict == FullCheck.due}');
  if (verdict == FullCheck.givenUp) {
    fail(
      '::error::$commit failed the full check ${conclusions.length} times and '
      'is not retried. Start `full check` by hand, or push a fix.',
    );
  }
}

Future<Object?> _ask(String path) async {
  final result = await Process.run('gh', <String>['api', path]);
  if (result.exitCode != 0) {
    throw ProcessException(
      'gh',
      <String>['api', path],
      '${result.stderr}'.trim(),
      result.exitCode,
    );
  }
  return jsonDecode('${result.stdout}');
}
