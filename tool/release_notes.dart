// The description of a release on GitHub: the downloads, what changed, and how
// to check where a file came from.
//
//   dart run tool/release_notes.dart <published directory> --repo owner/name
//       --tag v<day> --commit <sha> --changes <file> [--attested]

import 'dart:io';

import 'script_support.dart';

typedef _Package = ({String name, String file, List<String> architectures});

const List<({String mark, String title, List<_Package> packages})> _systems = [
  (
    mark: 'android',
    title: '<b>Android</b> 8+',
    packages: [
      (
        name: 'APK',
        file: 'verqis-android-*.apk',
        architectures: ['arm64', 'armv7'],
      ),
    ],
  ),
  (
    mark: 'windows',
    title: '<b>Windows</b> 10 / 11',
    packages: [
      (
        name: 'Installer',
        file: 'verqis-windows-*.exe',
        architectures: _desktop,
      ),
      (name: 'MSI', file: 'verqis-windows-*.msi', architectures: _desktop),
      (name: 'Portable', file: 'verqis-windows-*.zip', architectures: _desktop),
    ],
  ),
  (
    mark: 'linux',
    title: '<b>Linux</b>',
    packages: [
      (name: 'DEB', file: 'verqis-linux-*.deb', architectures: _desktop),
      (name: 'RPM', file: 'verqis-linux-*.rpm', architectures: _desktop),
      (
        name: 'Arch',
        file: 'verqis-linux-*.pkg.tar.zst',
        architectures: _desktop,
      ),
      (
        name: 'Portable',
        file: 'verqis-linux-*.tar.zst',
        architectures: _desktop,
      ),
    ],
  ),
];

const List<String> _desktop = ['arm64', 'x64'];
const List<String> _columns = ['arm64', 'x64', 'armv7'];

const List<({String picture, String title, String file})> _cards = [
  (
    picture: 'card-android',
    title: 'Android, APK arm64',
    file: 'verqis-android-arm64.apk',
  ),
  (
    picture: 'card-windows',
    title: 'Windows, installer x64',
    file: 'verqis-windows-x64.exe',
  ),
];

/// Slices of one card, which a space between them would cut apart.
const List<({String picture, String title, String file})> _linuxCard = [
  (
    picture: 'card-linux-deb',
    title: 'Linux, DEB x64',
    file: 'verqis-linux-x64.deb',
  ),
  (
    picture: 'card-linux-rpm',
    title: 'Linux, RPM x64',
    file: 'verqis-linux-x64.rpm',
  ),
  (
    picture: 'card-linux-arch',
    title: 'Linux, Arch x64',
    file: 'verqis-linux-x64.pkg.tar.zst',
  ),
];

/// A file missing from [published] leaves its cell empty and its card out.
String releaseDescription({
  required Set<String> published,
  required String repository,
  required String tag,
  required String commit,
  required String changes,
  required bool attested,
}) {
  String picture(String name, int height, String title) {
    String source(String theme) => Uri.https(
      'raw.githubusercontent.com',
      '/$repository/$commit/.github/release/$name-$theme.svg',
    ).toString();
    return '<picture>'
        '<source media="(prefers-color-scheme: dark)" srcset="${source('dark')}">'
        '<img src="${source('light')}" height="$height" align="absmiddle" alt="$title">'
        '</picture>';
  }

  String link(String file, String content) {
    final target = Uri.https(
      'github.com',
      '/$repository/releases/download/$tag/$file',
    );
    return '<a href="$target">$content</a>';
  }

  List<String> cards(List<({String picture, String title, String file})> all) =>
      [
        for (final card in all)
          if (published.contains(card.file))
            link(card.file, picture(card.picture, 84, card.title)),
      ];

  final linux = cards(_linuxCard);
  final top = [
    ...cards(_cards),
    if (linux.length == _linuxCard.length)
      [picture('card-linux', 84, 'Linux'), ...linux].join(),
  ];

  String cell(_Package package, String architecture) {
    final file = package.file.replaceFirst('*', architecture);
    if (!package.architectures.contains(architecture) ||
        !published.contains(file)) {
      return '<td></td>';
    }
    final title = '${package.name} $architecture';
    final pill = picture('pill-$architecture', 28, title);
    return '<td align="center">${link(file, pill)}</td>';
  }

  final notes = StringBuffer()
    ..writeln('<p align="center">')
    ..writeln(top.join('\n'))
    ..writeln('</p>')
    ..writeln()
    ..writeln('<table align="center">')
    ..writeln(
      '<tr><th>System</th><th>Package</th>'
      '<th>ARM64</th><th>x64</th><th>ARMv7</th></tr>',
    );
  for (final system in _systems) {
    for (final (index, package) in system.packages.indexed) {
      notes.write('<tr>');
      if (index == 0) {
        notes.write(
          '<td rowspan="${system.packages.length}">'
          '${picture('mark-${system.mark}', 16, '')}&nbsp; ${system.title}</td>',
        );
      }
      notes
        ..write('<td>${package.name}</td>')
        ..writeAll(_columns.map((column) => cell(package, column)))
        ..writeln('</tr>');
    }
  }
  notes
    ..writeln('</table>')
    ..writeln()
    ..writeln(changes.trim());
  if (attested) {
    notes
      ..writeln()
      ..writeln('## Where the files came from')
      ..writeln()
      ..writeln(
        'GitHub Actions built them from '
        '[`${commit.substring(0, 12)}`](https://github.com/$repository/tree/$commit) '
        'and signed a record of it. To check a download:',
      )
      ..writeln()
      ..writeln('```sh')
      ..writeln('gh attestation verify <file> --repo $repository')
      ..writeln('```');
  }
  return notes.toString();
}

void main(List<String> arguments) {
  String named(String name) {
    final index = arguments.indexOf(name);
    if (index < 0 || index + 1 >= arguments.length) {
      fail(
        'Usage: dart run tool/release_notes.dart <published directory> '
        '--repo owner/name --tag v<day> --commit <sha> --changes <file> '
        '[--attested]',
      );
    }
    return arguments[index + 1];
  }

  final repository = named('--repo');
  final tag = named('--tag');
  final commit = named('--commit');
  final changes = File(named('--changes')).readAsStringSync();
  final release = Directory(arguments.first);
  if (!release.existsSync()) fail('No ${release.path}.');
  stdout.write(
    releaseDescription(
      published: {
        for (final file in release.listSync()) file.uri.pathSegments.last,
      },
      repository: repository,
      tag: tag,
      commit: commit,
      changes: changes,
      attested: arguments.contains('--attested'),
    ),
  );
}
