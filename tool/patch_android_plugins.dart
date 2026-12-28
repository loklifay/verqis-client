// Gradle calls this for build-local copies, so the Pub cache and SDK stay
// intact.
import 'dart:convert';
import 'dart:io';

void main(List<String> arguments) {
  try {
    if (arguments case [final spec, final name, final source, final output]) {
      final configuration = jsonDecode(File(spec).readAsStringSync());
      if (configuration case final Map<String, Object?> plugins) {
        prepareAndroidPlugin(
          plugins[name],
          source: Directory(source),
          output: Directory(output),
        );
        return;
      }
    }
    throw const FormatException(
      'Usage: patch_android_plugins.dart <spec.json> <plugin> <main> <output>',
    );
  } on Object catch (error) {
    stderr.writeln('Android plugin patch failed: $error');
    exitCode = 1;
  }
}

String replaceAndroidPluginText(
  String text,
  String before,
  String after, {
  required String path,
}) {
  final crlf = text.contains('\r\n');
  final normalized = text.replaceAll('\r\n', '\n');
  final matches = before.isEmpty ? 0 : before.allMatches(normalized).length;
  if (matches != 1) {
    throw FormatException(
      '$path: patch matched $matches times, expected once. '
      'Review the upstream change and android/plugin-patches.json.',
    );
  }
  final patched = normalized.replaceFirst(before, after);
  return crlf ? patched.replaceAll('\n', '\r\n') : patched;
}

void prepareAndroidPlugin(
  Object? configuration, {
  required Directory source,
  required Directory output,
}) {
  if (configuration case {
    'namespace': final String namespace,
    'files': final Map<String, Object?> patches,
  }) {
    final sourcePath = _canonical(source);
    final outputPath = _canonical(output);
    if (outputPath.startsWith(sourcePath) ||
        sourcePath.startsWith(outputPath)) {
      throw const FormatException(
        'Patch output must be separate from upstream.',
      );
    }

    final files = <String, List<int>>{
      'AndroidManifest.xml': File('${source.path}/AndroidManifest.xml')
          .readAsBytesSync(),
    };
    if (patches.isNotEmpty) {
      for (final entity in Directory(
        '${source.path}/kotlin',
      ).listSync(recursive: true, followLinks: false)) {
        if (entity is File) {
          final relative = entity.path
              .substring(source.path.length + 1)
              .replaceAll('\\', '/');
          files[relative] = entity.readAsBytesSync();
        }
      }
    }
    final replacements = <String, Object?>{
      'AndroidManifest.xml': [
        {'before': 'package="$namespace"', 'after': ''},
      ],
      ...patches,
    };
    for (final entry in replacements.entries) {
      final original = files[entry.key];
      if (original == null || entry.value is! List<Object?>) {
        throw FormatException(
          'Missing source or invalid patches for ${entry.key}.',
        );
      }
      var text = utf8.decode(original);
      final changes = entry.value;
      if (changes is List<Object?>) {
        for (final change in changes) {
          if (change case {
            'before': final String before,
            'after': final String after,
          }) {
            text = replaceAndroidPluginText(
              text,
              before,
              after,
              path: entry.key,
            );
          } else {
            throw FormatException('Invalid replacement for ${entry.key}.');
          }
        }
      }
      files[entry.key] = utf8.encode(text);
    }

    output.createSync(recursive: true);
    for (final entity in output.listSync(recursive: true, followLinks: false)) {
      if (entity is File) {
        final relative = entity.path
            .substring(output.path.length + 1)
            .replaceAll('\\', '/');
        if (!files.containsKey(relative)) entity.deleteSync();
      }
    }
    for (final entry in files.entries) {
      final target = File('${output.path}/${entry.key}');
      target.parent.createSync(recursive: true);
      target.writeAsBytesSync(entry.value);
    }
  } else {
    throw const FormatException('Invalid or missing Android plugin patch.');
  }
}

/// Only resolution expands an 8.3 name, so the nearest existing ancestor is
/// resolved.
String _canonical(Directory directory) {
  var existing = directory.absolute;
  final missing = <String>[];
  while (!existing.existsSync() && existing.parent.path != existing.path) {
    missing.insert(0, existing.uri.pathSegments.lastWhere((s) => s.isNotEmpty));
    existing = existing.parent;
  }
  final resolved = Directory(existing.resolveSymbolicLinksSync()).uri;
  return resolved
      .resolve(missing.map((s) => '$s/').join())
      .normalizePath()
      .toFilePath()
      .toLowerCase();
}
