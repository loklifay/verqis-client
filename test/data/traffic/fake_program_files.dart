import 'package:verqis_client/data/traffic/program_path.dart';
import 'package:verqis_client/data/traffic/program_replacement.dart';

/// A disk that holds only [files], compared as [programKey] compares them:
/// without case for a Windows path, as written for a POSIX one.
final class FakeProgramFiles implements ProgramFiles {
  FakeProgramFiles(List<String> files)
    : _files = [for (final file in files) file.split(_separator)];

  static final RegExp _separator = RegExp(r'[\\/]');

  final List<List<String>> _files;

  @override
  Future<List<String>> directories(String path) async {
    final parent = path.split(_separator);
    return {
      for (final file in _files)
        if (file.length > parent.length + 1 && _startsWith(file, parent, path))
          file[parent.length],
    }.toList();
  }

  @override
  Future<bool> exists(String path) async {
    final wanted = _keyOf(path.split(_separator), path);
    return _files.any((file) => _keyOf(file, path) == wanted);
  }

  static String _keyOf(List<String> segments, String path) =>
      programKey(segments.join(isWindowsPath(path) ? r'\' : '/'));

  static bool _startsWith(
    List<String> file,
    List<String> parent,
    String path,
  ) => _keyOf(file.sublist(0, parent.length), path) == _keyOf(parent, path);
}
