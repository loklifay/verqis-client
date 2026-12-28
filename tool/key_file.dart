// Where a key generator writes its private key and when it refuses to.

import 'dart:io';

import 'script_support.dart';

/// Throws a [ScriptFailure] when the file is there already.
File newKeyFile(List<String> arguments, String defaultPath, String reason) {
  if (!File('pubspec.yaml').existsSync()) {
    throw const ScriptFailure('Run this from the project root.');
  }
  final index = arguments.indexOf('--key');
  final file = File(
    index >= 0 && index + 1 < arguments.length
        ? arguments[index + 1]
        : defaultPath,
  );
  if (file.existsSync()) {
    throw ScriptFailure('${file.path} is already there. $reason');
  }
  return file;
}
