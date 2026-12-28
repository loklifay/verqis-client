import 'dart:io';

import 'package:meta/meta.dart';

/// An application of the XDG menu, by the program it starts.
@immutable
final class LinuxApplication {
  const LinuxApplication({
    required this.executable,
    required this.name,
    required this.icon,
    required this.hidden,
    this.browser = false,
  });

  /// With every link resolved, as `/proc/<pid>/exe` names the running program.
  final String executable;

  final String name;

  /// A theme name or an absolute path.
  final String? icon;

  /// `NoDisplay`: kept off the menu, like a helper.
  final bool hidden;

  /// Some entry of it takes `http` links.
  final bool browser;
}

/// The XDG directories an application and its icon are looked for in, the
/// first winning.
@immutable
final class XdgDirectories {
  const XdgDirectories({required this.data, required this.searchPath});

  factory XdgDirectories.of(Map<String, String> environment) {
    final home = environment['HOME'] ?? '';
    final dataHome = environment['XDG_DATA_HOME'] ?? '$home/.local/share';
    final dataDirs =
        environment['XDG_DATA_DIRS'] ?? '/usr/local/share:/usr/share';
    return XdgDirectories(
      data: <String>[
        dataHome,
        ...dataDirs.split(':').where((path) => path.isNotEmpty),
      ],
      searchPath: (environment['PATH'] ?? '/usr/local/bin:/usr/bin:/bin')
          .split(':')
          .where((path) => path.isNotEmpty)
          .toList(),
    );
  }

  final List<String> data;
  final List<String> searchPath;
}

@visibleForTesting
@immutable
final class DesktopEntry {
  const DesktopEntry({
    required this.name,
    required this.exec,
    this.tryExec,
    this.icon,
    this.noDisplay = false,
    this.opensWebLinks = false,
  });

  final String name;
  final String exec;
  final String? tryExec;
  final String? icon;
  final bool noDisplay;
  final bool opensWebLinks;
}

/// The `[Desktop Entry]` group of an application that is meant to be shown.
/// [locales] are tried in order for the name, most specific first.
@visibleForTesting
DesktopEntry? parseDesktopEntry(
  String text, {
  List<String> locales = const [],
}) {
  final values = <String, String>{};
  var inEntry = false;
  for (final raw in text.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    if (line.startsWith('[')) {
      inEntry = line == '[Desktop Entry]';
      continue;
    }
    if (!inEntry) continue;
    final equals = line.indexOf('=');
    if (equals <= 0) continue;
    values.putIfAbsent(
      line.substring(0, equals).trim(),
      () => line.substring(equals + 1).trim(),
    );
  }
  if (values['Type'] != 'Application' || values['Hidden'] == 'true') {
    return null;
  }
  final exec = values['Exec'];
  final name = [
    for (final locale in locales) values['Name[$locale]'],
    values['Name'],
  ].nonNulls.firstOrNull;
  if (exec == null || exec.isEmpty || name == null) return null;
  return DesktopEntry(
    name: name,
    exec: exec,
    tryExec: values['TryExec'],
    icon: values['Icon'],
    noDisplay: values['NoDisplay'] == 'true',
    opensWebLinks: (values['MimeType'] ?? '')
        .split(';')
        .any((type) => type.trim() == 'x-scheme-handler/http'),
  );
}

/// The program an `Exec` line starts: its first argument, past `env` and the
/// variables it sets.
@visibleForTesting
String? commandOf(String exec) {
  final arguments = _arguments(exec);
  var index = 0;
  if (arguments.firstOrNull == 'env' ||
      arguments.firstOrNull == '/usr/bin/env') {
    index = 1;
    while (index < arguments.length) {
      final argument = arguments[index];
      if (argument == '-u' || argument == '-C') {
        index += 2;
      } else if (argument.contains('=') || argument.startsWith('-')) {
        index++;
      } else {
        break;
      }
    }
  }
  return index < arguments.length ? arguments[index] : null;
}

/// Quoting as the Desktop Entry specification defines it for `Exec`.
List<String> _arguments(String exec) {
  final arguments = <String>[];
  final current = StringBuffer();
  var quoted = false;
  var started = false;
  for (var index = 0; index < exec.length; index++) {
    final character = exec[index];
    if (quoted && character == r'\' && index + 1 < exec.length) {
      current.write(exec[++index]);
    } else if (character == '"') {
      quoted = !quoted;
      started = true;
    } else if (!quoted && (character == ' ' || character == '\t')) {
      if (started) arguments.add(current.toString());
      current.clear();
      started = false;
    } else {
      current.write(character);
      started = true;
    }
  }
  if (started) arguments.add(current.toString());
  return arguments;
}

/// Flatpak and Snap start the program in a sandbox, where it runs under a path
/// of its own, so the launcher itself is no choice.
bool _sandboxLauncher(String command) =>
    command.split('/').last == 'flatpak' || command.startsWith('/snap/bin/');

/// Synchronous: run it off the UI isolate.
List<LinuxApplication> readApplications(
  XdgDirectories directories, {
  List<String> locales = const [],
  String? exclude,
}) {
  final seenIds = <String>{};
  final byExecutable = <String, LinuxApplication>{};
  for (final data in directories.data) {
    final root = Directory('$data/applications');
    if (!root.existsSync()) continue;
    final files =
        root
            .listSync(recursive: true, followLinks: false)
            .whereType<File>()
            .where((file) => file.path.endsWith('.desktop'))
            .toList()
          ..sort((left, right) => left.path.compareTo(right.path));
    for (final file in files) {
      // The desktop file ID: an earlier directory's copy overrides this one.
      final id = file.path
          .substring(root.path.length + 1)
          .replaceAll(Platform.pathSeparator, '-');
      if (!seenIds.add(id)) continue;
      final String text;
      try {
        text = file.readAsStringSync();
      } on FileSystemException {
        continue;
      }
      final entry = parseDesktopEntry(text, locales: locales);
      if (entry == null) continue;
      if (entry.tryExec case final String tryExec
          when _resolve(tryExec, directories.searchPath) == null) {
        continue;
      }
      final command = commandOf(entry.exec);
      if (command == null || _sandboxLauncher(command)) continue;
      final executable = _resolve(command, directories.searchPath);
      if (executable == null || executable == exclude) continue;
      final first = byExecutable[executable];
      if (first != null && (first.browser || !entry.opensWebLinks)) continue;
      byExecutable[executable] = LinuxApplication(
        executable: executable,
        name: first?.name ?? entry.name,
        icon: first == null ? entry.icon : first.icon,
        hidden: first?.hidden ?? entry.noDisplay,
        browser: entry.opensWebLinks,
      );
    }
  }
  return byExecutable.values.toList()..sort(
    (left, right) =>
        left.name.toLowerCase().compareTo(right.name.toLowerCase()),
  );
}

String? _resolve(String command, List<String> searchPath) {
  final candidates = command.contains('/')
      ? <String>[command]
      : <String>[for (final directory in searchPath) '$directory/$command'];
  for (final candidate in candidates) {
    final file = File(candidate);
    if (!file.existsSync()) continue;
    try {
      return file.resolveSymbolicLinksSync();
    } on FileSystemException {
      continue;
    }
  }
  return null;
}

/// Exact first, then the nearest larger, then the nearest smaller: a larger
/// one scales down cleanly.
const List<int> _iconSizes = <int>[
  16,
  22,
  24,
  32,
  48,
  64,
  96,
  128,
  192,
  256,
  512,
];

/// A PNG of [icon] from the hicolor theme every application installs into, or
/// from pixmaps. Synchronous: run it off the UI isolate.
String? findIcon(String icon, int size, XdgDirectories directories) {
  if (icon.startsWith('/')) {
    return icon.endsWith('.png') && File(icon).existsSync() ? icon : null;
  }
  final sizes = [
    ..._iconSizes.where((candidate) => candidate >= size),
    ..._iconSizes.where((candidate) => candidate < size).toList().reversed,
  ];
  for (final candidate in sizes) {
    for (final data in directories.data) {
      final path = '$data/icons/hicolor/${candidate}x$candidate/apps/$icon.png';
      if (File(path).existsSync()) return path;
    }
  }
  for (final data in directories.data) {
    final path = '$data/pixmaps/$icon.png';
    if (File(path).existsSync()) return path;
  }
  return null;
}
