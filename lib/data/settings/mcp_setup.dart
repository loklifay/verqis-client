import 'dart:io';

import '../../core/file_paths.dart';
import 'mcp_access_repository.dart';

/// The console as the installer lays it out: in `bin` beside the window.
File consoleBesideWindow() => besideExecutable(
  pathIn('bin', Platform.isWindows ? 'verqis.exe' : 'verqis'),
);

/// The form Claude Code documents for a local server with a variable.
String claudeCodeSetup({required String executable, required String token}) =>
    'claude mcp add --transport stdio --scope user '
    '--env $mcpTokenVariable=$token verqis -- "$executable" mcp';

/// Single quotes, so a Windows path needs no escaping in TOML.
String codexSetup({required String executable, required String token}) =>
    '[mcp_servers.verqis]\n'
    "command = '$executable'\n"
    "args = ['mcp']\n"
    "env = { $mcpTokenVariable = '$token' }";
