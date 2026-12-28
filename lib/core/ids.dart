import 'dart:math';

/// Random, not sequential: documents merge with backups, where a counter would
/// collide.
String newLocalId([int bytes = 16]) {
  final random = Random.secure();
  return List.generate(
    bytes,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

/// A random (version 4) UUID, lower-case and without braces.
String newUuid() {
  final random = Random.secure();
  final raw = [for (var i = 0; i < 16; i++) random.nextInt(256)];
  raw[6] = (raw[6] & 0x0f) | 0x40;
  raw[8] = (raw[8] & 0x3f) | 0x80;
  final hex = [for (final byte in raw) byte.toRadixString(16).padLeft(2, '0')]
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

/// Alphanumeric only, as `Utils::getRandomString`: it is substituted into a
/// server-side shell script.
String newSecret([int length = 16]) {
  const String alphabet =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
  final random = Random.secure();
  return List.generate(
    length,
    (_) => alphabet[random.nextInt(alphabet.length)],
  ).join();
}
