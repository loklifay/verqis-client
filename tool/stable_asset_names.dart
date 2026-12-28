// What a release publishes: its files side by side, as GitHub keeps them,
// under names without the version, so that `releases/latest/download/<name>`
// always serves the newest build.
//
//   dart run tool/stable_asset_names.dart <release directory>
//       <directory to publish>

import 'dart:io';

import 'script_support.dart';

/// The name without the version, or null for a file that keeps none.
String? stableName(String file) {
  final rules = <RegExp, String>{
    RegExp(r'^verqis-[\d.+]+-arm64-v8a\.apk$'): 'verqis-android-arm64.apk',
    RegExp(r'^verqis-[\d.+]+-armeabi-v7a\.apk$'): 'verqis-android-armv7.apk',
    RegExp(r'^VerqisSetup-[\d.+]+-(x64|arm64)\.exe$'): r'verqis-windows-$1.exe',
    RegExp(r'^Verqis-[\d.+]+-(x64|arm64)\.msi$'): r'verqis-windows-$1.msi',
    RegExp(r'^Verqis-[\d.+]+-windows-(x64|arm64)\.zip$'):
        r'verqis-windows-$1.zip',
    RegExp(r'^verqis_[\d.]+-\d+_amd64\.deb$'): 'verqis-linux-x64.deb',
    RegExp(r'^verqis_[\d.]+-\d+_arm64\.deb$'): 'verqis-linux-arm64.deb',
    RegExp(r'^verqis-[\d.]+-\d+\.x86_64\.rpm$'): 'verqis-linux-x64.rpm',
    RegExp(r'^verqis-[\d.]+-\d+\.aarch64\.rpm$'): 'verqis-linux-arm64.rpm',
    RegExp(r'^verqis-[\d.]+-\d+-x86_64\.pkg\.tar\.zst$'):
        'verqis-linux-x64.pkg.tar.zst',
    RegExp(r'^verqis-[\d.]+-\d+-aarch64\.pkg\.tar\.zst$'):
        'verqis-linux-arm64.pkg.tar.zst',
    RegExp(r'^Verqis-[\d.+]+-linux-(x64|arm64)\.tar\.zst$'):
        r'verqis-linux-$1.tar.zst',
  };
  for (final MapEntry(key: pattern, value: name) in rules.entries) {
    final match = pattern.firstMatch(file);
    if (match == null) continue;
    return name.replaceAllMapped(
      RegExp(r'\$(\d)'),
      (group) => match.group(int.parse(group[1] ?? '0')) ?? '',
    );
  }
  return null;
}

void main(List<String> arguments) {
  if (arguments.length != 2) {
    fail(
      'Usage: dart run tool/stable_asset_names.dart <release directory> '
      '<directory to publish>',
    );
  }
  final release = Directory(arguments.first);
  if (!release.existsSync()) fail('No ${release.path}.');
  final published = Directory(arguments.last)..createSync(recursive: true);
  final taken = <String, String>{};
  for (final part in release.listSync()) {
    if (part.uri == release.uri.resolve('symbols/')) continue;
    final files = part is Directory
        ? part.listSync(recursive: true).whereType<File>()
        : <File>[if (part is File) part];
    for (final file in files) {
      final own = file.uri.pathSegments.last;
      final name = stableName(own) ?? own;
      final earlier = taken[name];
      if (earlier != null) {
        fail('$earlier and ${file.path} both become $name.');
      }
      taken[name] = file.path;
      file.copySync('${published.path}/$name');
      stdout.writeln('$name ← ${file.path}');
    }
  }
  if (taken.isEmpty) fail('No release files in ${release.path}.');
}
