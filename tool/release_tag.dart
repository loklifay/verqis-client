// The commit a release is built from, settled before anything is built.
//
//   dart tool/release_tag.dart resolve <tag> [--event <sha>]
//   dart tool/release_tag.dart verify <tag> <commit>
//   dart tool/release_tag.dart prepare <service commit>

import 'dart:io';

import 'gen_version.dart'
    show
        pubspecPath,
        readFullVersion,
        readVersion,
        render,
        stamp,
        tagOf,
        target;
import 'pin_service.dart' show pinFile;
import 'script_support.dart';

typedef ReleaseTag = ({String commit, String version});

Future<void> main(List<String> arguments) async {
  final String? complaint;
  switch (arguments) {
    case ['resolve', final tag]:
      complaint = await _resolve(tag, null);
    case ['resolve', final tag, '--event', final event]:
      complaint = await _resolve(tag, event);
    case ['verify', final tag, final commit]:
      complaint = await movedComplaint(Directory.current, tag, commit);
    case ['prepare', final service]:
      final (version, refusal) = prepareRelease(
        Directory.current,
        service: service,
        day: DateTime.now().toUtc(),
      );
      if (version != null) stdout.writeln(version);
      complaint = refusal;
    default:
      fail(
        'Usage: dart tool/release_tag.dart '
        'resolve <tag> [--event <sha>] | verify <tag> <commit> | '
        'prepare <service commit>',
        64,
      );
  }
  if (complaint != null) fail('::error::$complaint');
}

Future<String?> _resolve(String tag, String? event) async {
  final (release, complaint) = await resolveTag(
    Directory.current,
    tag,
    event: event,
  );
  if (release != null) {
    stdout
      ..writeln('sha=${release.commit}')
      ..writeln('version=${release.version}');
  }
  return complaint;
}

/// [event] is the commit or the tag object the push of [tag] named.
Future<(ReleaseTag?, String?)> resolveTag(
  Directory checkout,
  String tag, {
  String? event,
}) async {
  final named = 'refs/tags/$tag';
  final commit = await _revision(checkout, '$named^{commit}');
  if (commit == null) return (null, '$tag is not a tag of this repository');
  if (await _revision(checkout, 'HEAD') != commit) {
    return (null, 'the checkout is not at $tag, which names $commit');
  }
  if (event != null &&
      event != commit &&
      event != await _revision(checkout, named)) {
    return (null, '$tag names $commit, and the push was of $event');
  }
  final version = readFullVersion(File('${checkout.path}/$pubspecPath'));
  if (tag != tagOf(version)) {
    return (null, '$tag does not name the version in $pubspecPath ($version)');
  }
  return ((commit: commit, version: version), null);
}

/// The version to release on [day], stamped into [checkout] beside the pinned
/// [service]. A version of that day is kept, so a run started again changes
/// nothing.
(String?, String?) prepareRelease(
  Directory checkout, {
  required String service,
  required DateTime day,
}) {
  if (!RegExp(r'^[0-9a-f]{40}$').hasMatch(service)) {
    return (null, '$service is not a commit of the service');
  }
  final pubspec = File('${checkout.path}/$pubspecPath');
  final today = '${day.year}.${day.month}.${day.day}';
  if (readVersion(pubspec) != today) {
    final stamped = stamp(pubspec.readAsLinesSync(), day);
    pubspec.writeAsStringSync('${stamped.join('\n')}\n');
    File(
      '${checkout.path}/$target',
    ).writeAsStringSync(render(readVersion(pubspec), readFullVersion(pubspec)));
  }
  File('${checkout.path}/$pinFile').writeAsStringSync('$service\n');
  return (readFullVersion(pubspec), null);
}

/// Null while [tag] on `origin` still names [commit].
Future<String?> movedComplaint(
  Directory checkout,
  String tag,
  String commit,
) async {
  final named = 'refs/tags/$tag';
  final listing = await _git(checkout, <String>[
    'ls-remote',
    '--exit-code',
    'origin',
    named,
    '$named^{}',
  ]);
  if (listing == null) return 'origin has no tag $tag, or did not answer';
  final references = <String, String>{
    for (final line in listing.split('\n'))
      if (line.trim().split('\t') case [final revision, final name])
        name: revision,
  };
  // Only an annotated tag has the second line, which is its commit.
  final current = references['$named^{}'] ?? references[named];
  return current == commit
      ? null
      : '$tag names $current on origin, and this release was built from '
            '$commit';
}

Future<String?> _revision(Directory checkout, String name) =>
    _git(checkout, <String>['rev-parse', '--verify', '--quiet', name]);

Future<String?> _git(Directory checkout, List<String> arguments) async {
  final result = await Process.run(
    'git',
    arguments,
    workingDirectory: checkout.path,
  );
  if (result.exitCode == 0) return '${result.stdout}'.trim();
  stderr.write(result.stderr);
  return null;
}
