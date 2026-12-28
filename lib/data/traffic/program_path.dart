/// What two spellings of one program meet under: a Windows path names its file
/// in any case, a POSIX path and an Android package are matched as written.
/// Read off the path, not the host, so a list carried between machines holds.
String programKey(String path) =>
    isWindowsPath(path) ? path.toLowerCase() : path;

/// A drive letter with either slash, or a UNC share.
bool isWindowsPath(String path) => _windowsPath.hasMatch(path);

final RegExp _windowsPath = RegExp(r'^(?:[A-Za-z]:[\\/]|\\\\[^\\])');

/// A folder in a list of programs ends in its separator, which the path of a
/// file never does. The service applies the rule to every program under it.
bool isProgramFolder(String path) => path.endsWith(r'\') || path.endsWith('/');

/// [folder] as a list of programs names it.
String programFolderEntry(String folder) => isProgramFolder(folder)
    ? folder
    : '$folder${isWindowsPath(folder) ? r'\' : '/'}';

/// The folder's own name, which a row shows as a program's file name.
String programFolderName(String entry) {
  final trimmed = entry.replaceFirst(RegExp(r'[\\/]+$'), '');
  final separator = trimmed.lastIndexOf(RegExp(r'[\\/]'));
  final name = separator < 0 ? trimmed : trimmed.substring(separator + 1);
  return name.isEmpty ? entry : name;
}
