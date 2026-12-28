// `android/app/build.gradle.kts` reads the same sources in the same order.

import 'dart:io';

const String secretsPath = '../.env';

String? secret(String name) {
  final set = Platform.environment[name] ?? '';
  if (set.isNotEmpty) return set;

  final file = File(secretsPath);
  if (!file.existsSync()) return null;
  for (final line in file.readAsLinesSync()) {
    final trimmed = line.trim();
    final separator = trimmed.indexOf('=');
    if (trimmed.startsWith('#') || separator <= 0) continue;
    if (trimmed.substring(0, separator).trim() != name) continue;
    final value = trimmed
        .substring(separator + 1)
        .trim()
        .replaceAll(RegExp('^["\']|["\']\$'), '');
    if (value.isNotEmpty) return value;
  }
  return null;
}
