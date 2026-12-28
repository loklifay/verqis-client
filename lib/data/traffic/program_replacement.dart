import 'dart:io';

import '../../core/logging/app_logger.dart';
import 'program_path.dart';

const AppLogger _logger = AppLogger('split');

/// The two questions the search asks of the disk.
abstract interface class ProgramFiles {
  /// Names of the directories directly under [path], none where it cannot be
  /// read.
  Future<List<String>> directories(String path);

  Future<bool> exists(String path);
}

final class IoProgramFiles implements ProgramFiles {
  const IoProgramFiles();

  @override
  Future<List<String>> directories(String path) async {
    final directory = Directory(path);
    if (!await directory.exists()) return const <String>[];
    try {
      return [
        await for (final entry in directory.list(followLinks: false))
          if (entry is Directory) _lastSegment(entry.path),
      ];
    } on FileSystemException catch (error) {
      // Never the path: it names what the person runs.
      _logger.debug(
        'A program directory could not be listed: ${error.osError}',
      );
      return const <String>[];
    }
  }

  @override
  Future<bool> exists(String path) => File(path).exists();
}

/// A file likely to be the program at [path] after an update moved it: the
/// same file under a newer sibling of a version directory, or the one
/// installed program of the same file name. Only offered, never applied.
Future<String?> findProgramReplacement(
  String path,
  ProgramFiles files, {
  Iterable<String> installed = const <String>[],
}) async {
  final segments = path.split(_separator);
  if (segments.length < 3) return null;
  String folded(String text) => isWindowsPath(path) ? text.toLowerCase() : text;
  final separator = path.contains(r'\') ? r'\' : '/';

  for (var index = segments.length - 2; index > 0; index--) {
    final version = _versionOf(segments[index]);
    if (version == null) continue;
    final parent = segments.sublist(0, index).join(separator);
    final rest = segments.sublist(index + 1).join(separator);
    final shape = folded(_shapeOf(segments[index]));

    String? best;
    List<int>? bestVersion;
    for (final sibling in await files.directories(parent)) {
      if (folded(_shapeOf(sibling)) != shape) continue;
      final candidate = _versionOf(sibling);
      if (candidate == null || _compare(candidate, version) <= 0) continue;
      if (bestVersion != null && _compare(candidate, bestVersion) <= 0) {
        continue;
      }
      final candidatePath = [parent, sibling, rest].join(separator);
      if (!await files.exists(candidatePath)) continue;
      best = candidatePath;
      bestVersion = candidate;
    }
    if (best != null) return best;
  }

  final name = folded(segments.last);
  final key = programKey(path);
  final namesakes = {
    for (final program in installed)
      if (folded(_lastSegment(program)) == name && programKey(program) != key)
        programKey(program): program,
  };
  if (namesakes.length != 1) return null;
  final namesake = namesakes.values.single;
  return await files.exists(namesake) ? namesake : null;
}

final RegExp _separator = RegExp(r'[\\/]');

/// A version is numbers joined by dots: `1.0.9001`, `2024.1`. A bare number is
/// not one, or `Office16` and `x64` would pass for versions.
final RegExp _version = RegExp(r'\d+(?:\.\d+)+');

List<int>? _versionOf(String segment) {
  final text = _version.firstMatch(segment)?[0];
  if (text == null) return null;
  final parts = [for (final part in text.split('.')) int.tryParse(part)];
  return parts.contains(null) ? null : parts.whereType<int>().toList();
}

String _shapeOf(String segment) => segment.replaceFirst(_version, '#');

int _compare(List<int> a, List<int> b) {
  for (var index = 0; index < a.length || index < b.length; index++) {
    final left = index < a.length ? a[index] : 0;
    final right = index < b.length ? b[index] : 0;
    if (left != right) return left.compareTo(right);
  }
  return 0;
}

String _lastSegment(String path) => path.split(_separator).last;
