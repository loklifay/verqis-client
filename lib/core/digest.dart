import 'package:cryptography/dart.dart';

/// Lower-case hex SHA-256.
String sha256Hex(List<int> bytes) => const DartSha256()
    .hashSync(bytes)
    .bytes
    .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
    .join();
