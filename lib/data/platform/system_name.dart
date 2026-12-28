import 'dart:io';

final RegExp _windowsBuild = RegExp(r'Build (\d+)');
final RegExp _release = RegExp(r'\d+(\.\d+)*');
final RegExp _windowsRelease = RegExp(r'(\d+\.\d+) \(Build (\d+)\)');

String systemName() =>
    systemNameOf(Platform.operatingSystem, Platform.operatingSystemVersion);

/// [version] differs per platform, and Android's carries no release at all.
/// What cannot be read out of it is left off.
String systemNameOf(String operatingSystem, String version) =>
    switch (operatingSystem) {
      'windows' => _windows(version),
      'macos' => _released('macOS', version),
      'ios' => _released('iOS', version),
      'android' => 'Android',
      'linux' => 'Linux',
      'fuchsia' => 'Fuchsia',
      final other => other,
    };

/// Windows 11 reports version 10.0, only the build tells them apart.
String _windows(String version) =>
    switch (int.tryParse(_windowsBuild.firstMatch(version)?.group(1) ?? '')) {
      final build? when build >= 22000 => 'Windows 11',
      final build? when build >= 10240 => 'Windows 10',
      _ => 'Windows',
    };

String _released(String name, String version) =>
    switch (_release.firstMatch(version)?.group(0)) {
      final release? => '$name $release',
      _ => name,
    };

/// The family alone, as a subscription panel lists devices.
String systemFamily() => switch (Platform.operatingSystem) {
  'windows' => 'Windows',
  'macos' => 'macOS',
  'ios' => 'iOS',
  'android' => 'Android',
  'linux' => 'Linux',
  final other => other,
};

/// Windows as `10.0.26200`, Linux's kernel string is left off.
String? systemReleaseOf(String operatingSystem, String version) =>
    switch (operatingSystem) {
      'windows' => switch (_windowsRelease.firstMatch(version)) {
        final match? => '${match.group(1)}.${match.group(2)}',
        null => null,
      },
      'macos' || 'ios' => _release.firstMatch(version)?.group(0),
      _ => null,
    };
