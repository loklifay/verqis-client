import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/release_tag.dart';

void main() {
  const tag = 'v2026.12.5';
  late Directory root;
  late Directory origin;
  late Directory checkout;

  String git(Directory directory, List<String> arguments) {
    final result = Process.runSync('git', [
      '-c',
      'user.name=tester',
      '-c',
      'user.email=tester@example.com',
      '-c',
      'commit.gpgsign=false',
      '-c',
      'tag.gpgsign=false',
      '-c',
      'core.autocrlf=false',
      ...arguments,
    ], workingDirectory: directory.path);
    if (result.exitCode != 0) fail('git $arguments: ${result.stderr}');
    return '${result.stdout}'.trim();
  }

  String commit(String version) {
    File('${origin.path}/pubspec.yaml')
        .writeAsStringSync('name: app\nversion: $version\n');
    git(origin, ['add', '.']);
    git(origin, ['commit', '--allow-empty', '--quiet', '-m', version]);
    return git(origin, ['rev-parse', 'HEAD']);
  }

  void check(String reference) {
    git(root, ['clone', '--quiet', origin.path, checkout.path]);
    git(checkout, ['checkout', '--quiet', '--detach', reference]);
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('release_tag');
    origin = Directory('${root.path}/origin')..createSync();
    checkout = Directory('${root.path}/checkout');
    git(origin, ['init', '--quiet', '--initial-branch=main']);
  });

  tearDown(() => root.deleteSync(recursive: true));

  test('a tag of the stamped version gives its commit', () async {
    final released = commit('2026.12.5+1');
    git(origin, ['tag', tag]);
    check('refs/tags/$tag');

    expect(await resolveTag(checkout, tag, event: released), (
      (commit: released, version: '2026.12.5+1'),
      null,
    ));
  });

  test('an annotated tag gives the commit under it', () async {
    final released = commit('2026.12.5+1');
    git(origin, ['tag', '--annotate', '-m', 'release', tag]);
    final object = git(origin, ['rev-parse', 'refs/tags/$tag']);
    check('refs/tags/$tag');

    expect(object, isNot(released));
    for (final event in [released, object, null]) {
      final (release, complaint) = await resolveTag(
        checkout,
        tag,
        event: event,
      );
      expect(release?.commit, released);
      expect(complaint, isNull);
    }
    expect(await movedComplaint(checkout, tag, released), isNull);
  });

  test('a branch of the same name does not stand in for the tag', () async {
    final released = commit('2026.12.5+1');
    git(origin, ['tag', tag]);
    git(origin, ['branch', tag]);
    git(origin, ['checkout', '--quiet', 'refs/heads/$tag']);
    final later = commit('2026.12.5+1');
    check('refs/tags/$tag');

    expect((await resolveTag(checkout, tag)).$1?.commit, released);
    expect(
      (await resolveTag(checkout, tag, event: later)).$2,
      contains('the push was of $later'),
    );

    git(checkout, ['checkout', '--quiet', '--detach', later]);
    expect((await resolveTag(checkout, tag)).$2, contains('not at $tag'));
  });

  test('a branch alone is not a tag', () async {
    commit('2026.12.5+1');
    git(origin, ['branch', tag]);
    check('origin/$tag');

    expect((await resolveTag(checkout, tag)).$2, contains('not a tag'));
  });

  test('a tag of another version is refused', () async {
    commit('2026.12.6+1');
    git(origin, ['tag', tag]);
    check('refs/tags/$tag');

    expect((await resolveTag(checkout, tag)).$2, contains('2026.12.6+1'));
  });

  group('preparing a release', () {
    final service = 'a' * 40;
    final day = DateTime.utc(2026, 12, 5);

    String? prepare() {
      final (version, complaint) = prepareRelease(
        checkout,
        service: service,
        day: day,
      );
      expect(complaint, isNull);
      return version;
    }

    void track() {
      Directory('${origin.path}/lib/app').createSync(recursive: true);
      File('${origin.path}/lib/app/version.dart').writeAsStringSync('old\n');
      File('${origin.path}/service.ref').writeAsStringSync('old\n');
    }

    test('stamps the day and pins the service once', () {
      track();
      commit('2026.12.4+3');
      check('main');

      expect(prepare(), '2026.12.5+1');
      String read(String path) =>
          File('${checkout.path}/$path').readAsStringSync();
      expect(read('pubspec.yaml'), contains('version: 2026.12.5+1\n'));
      expect(read('lib/app/version.dart'), contains("'2026.12.5+1'"));
      expect(read('service.ref'), '$service\n');

      git(checkout, ['commit', '--all', '--quiet', '-m', 'stamped']);
      expect(prepare(), '2026.12.5+1');
      expect(git(checkout, ['status', '--porcelain']), isEmpty);
    });

    test('refuses a service that is no commit', () {
      track();
      commit('2026.12.5+1');
      check('main');

      final (version, complaint) = prepareRelease(
        checkout,
        service: 'main',
        day: day,
      );
      expect(version, isNull);
      expect(complaint, contains('not a commit'));
    });
  });

  test('a tag moved or removed after the build is refused', () async {
    final released = commit('2026.12.5+1');
    git(origin, ['tag', tag]);
    check('refs/tags/$tag');
    expect(await movedComplaint(checkout, tag, released), isNull);

    final later = commit('2026.12.5+1');
    git(origin, ['tag', '--force', tag]);
    expect(
      await movedComplaint(checkout, tag, released),
      contains('names $later'),
    );

    git(origin, ['tag', '--delete', tag]);
    expect(
      await movedComplaint(checkout, tag, released),
      contains('has no tag'),
    );
  });
}
