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

extension on _Package {
  String get mark => name.toLowerCase();
}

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
/// GitHub cuts a description in its list of releases at 10,000 characters, so
/// an address is written once, above everything, and optional tags are left out.
String releaseDescription({
  required Set<String> published,
  required String repository,
  required String tag,
  required String commit,
  required String changes,
  required bool attested,
}) {
  Uri drawing(String name) => Uri.https(
    'raw.githubusercontent.com',
    '/$repository/$tag/.github/release/$name.svg',
  );

  String picture(String name, int height, String title) {
    String source(String theme) => '${drawing('$name-$theme')}';
    return '<picture>'
        '<source media="(prefers-color-scheme: dark)" srcset="${source('dark')}">'
        '<img src="${source('light')}" height="$height" align="absmiddle" alt="$title">'
        '</picture>';
  }

  final files = <String, String>{};
  String link(String file, String content) {
    final name = files.putIfAbsent(file, () => 'f${files.length + 1}');
    return '[$content][$name]';
  }

  List<String> cards(List<({String picture, String title, String file})> all) =>
      [
        for (final card in all)
          if (published.contains(card.file))
            link(card.file, picture(card.picture, 84, card.title)),
      ];

  final top = [
    ...cards(_cards),
    if (_linuxCard.every((slice) => published.contains(slice.file)))
      [picture('card-linux', 84, 'Linux'), ...cards(_linuxCard)].join(),
  ];

  String cell(_Package package, String architecture) {
    final file = package.file.replaceFirst('*', architecture);
    if (!package.architectures.contains(architecture) ||
        !published.contains(file)) {
      return '<td>';
    }
    final pill = '![${package.name} $architecture][$architecture]';
    // A markdown picture sits on the baseline, and `<sub>` lowers it to the middle.
    return '<td align="center">\n\n<sub>${link(file, pill)}</sub>\n';
  }

  final table = StringBuffer()
    ..writeln('<table align="center">')
    ..writeln('<tr><th>System<th>Package<th>ARM64<th>x64<th>ARMv7');
  for (final system in _systems) {
    for (final (index, package) in system.packages.indexed) {
      table.write('<tr>');
      if (index == 0) {
        table.write(
          '<td rowspan="${system.packages.length}">'
          '${picture('mark-${system.mark}', 16, '')}&nbsp; ${system.title}',
        );
      }
      table
        ..write(
          '<td>\n\n<sub>![][${package.mark}]</sub>&nbsp; ${package.name}\n',
        )
        ..writeAll(_columns.map((column) => cell(package, column)))
        ..writeln();
    }
  }
  table.writeln('</table>');

  final notes = StringBuffer()
    ..writeAll([
      for (final mark in {
        for (final system in _systems)
          for (final package in system.packages) package.mark,
      })
        '[$mark]: ${drawing('pkg-$mark')}\n',
      for (final architecture in _columns)
        '[$architecture]: ${drawing('pill-$architecture')}\n',
      for (final MapEntry(key: file, value: name) in files.entries)
        '[$name]: https://github.com/$repository/releases/download/$tag/$file\n',
    ])
    ..writeln()
    ..writeln('<div align="center">')
    ..writeln()
    // GitHub breaks the line of a release wherever its markdown does.
    ..writeln(top.join(' '))
    ..writeln('</div>')
    ..writeln()
    ..writeln(table)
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
