import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/release_notes.dart';

void main() {
  const tag = 'v2026.11.7';
  const commit = '0123456789abcdef0123456789abcdef01234567';
  const download = 'https://github.com/owner/client/releases/download/$tag';
  const release = <String>{
    'verqis-android-arm64.apk',
    'verqis-android-armv7.apk',
    'verqis-windows-x64.exe',
    'verqis-windows-arm64.exe',
    'verqis-windows-x64.msi',
    'verqis-windows-arm64.msi',
    'verqis-windows-x64.zip',
    'verqis-windows-arm64.zip',
    'verqis-linux-x64.deb',
    'verqis-linux-arm64.deb',
    'verqis-linux-x64.rpm',
    'verqis-linux-arm64.rpm',
    'verqis-linux-x64.pkg.tar.zst',
    'verqis-linux-arm64.pkg.tar.zst',
    'verqis-linux-x64.tar.zst',
    'verqis-linux-arm64.tar.zst',
  };

  String describe(Set<String> published, {bool attested = false}) =>
      releaseDescription(
        published: published,
        repository: 'owner/client',
        tag: tag,
        commit: commit,
        changes: '- what changed\n',
        attested: attested,
      );

  Set<String> links(String notes) => <String>{
    for (final match in RegExp(
      r'^\[f\d+\]: (\S+)',
      multiLine: true,
    ).allMatches(notes))
      match[1] ?? '',
  };

  test('the table links every file of a release under its own name', () {
    expect(links(describe(release)), {
      for (final file in release) '$download/$file',
    });
  });

  test('a file the release lacks leaves no link and takes its card along', () {
    final notes = describe({
      ...release.where((file) => !file.endsWith('.deb')),
    });

    expect(links(notes), hasLength(release.length - 2));
    expect(notes, isNot(contains('card-linux')));
    expect(notes, isNot(contains('null')));
  });

  test('every picture is in the repository, and none there is left over', () {
    final pictures = RegExp(
      'https://raw.githubusercontent.com/owner/client/$tag/([^"\\s]+)',
    ).allMatches(describe(release)).map((match) => match[1] ?? '').toSet();

    expect(pictures, isNotEmpty);
    expect(pictures.where((path) => !File(path).existsSync()), isEmpty);
    expect(pictures, hasLength(Directory('.github/release').listSync().length));
  });

  test('the table ends where the list of releases still shows it', () {
    expect(describe(release).indexOf('</table>'), inInclusiveRange(1, 7300));
  });

  test('the names the pictures and links go by are the ones given', () {
    Set<String> all(RegExp pattern, String notes) => {
      for (final match in pattern.allMatches(notes)) match[1] ?? '',
    };

    for (final published in [
      release,
      {...release.where((file) => !file.endsWith('.deb'))},
    ]) {
      final notes = describe(published);
      expect(
        all(RegExp(r'\]\[(\w+)\]'), notes),
        all(RegExp(r'^\[(\w+)\]: https://', multiLine: true), notes),
      );
    }
  });

  test('only an attested release says how to verify it', () {
    const command = 'gh attestation verify <file> --repo owner/client';

    expect(describe(release), isNot(contains(command)));
    expect(describe(release, attested: true), contains(command));
  });
}
