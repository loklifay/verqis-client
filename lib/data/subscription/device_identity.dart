import 'dart:convert';
import 'dart:math';

import 'package:meta/meta.dart';

import '../../core/digest.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../storage/secure_store.dart';

const AppLogger _logger = AppLogger('device');

const String _secretKey = 'Device/secret';
const int _secretLength = 32;

/// What a subscription allowed to may say about this device.
@immutable
final class DeviceIdentity {
  const DeviceIdentity({
    required this.secret,
    required this.system,
    this.release,
  });

  final List<int> secret;
  final String system;
  final String? release;

  /// One id per provider host: two providers cannot match this device, and a
  /// provider sees the same one whatever token its address carries.
  Map<String, String> headersFor(Uri address) {
    final id = sha256Hex([
      ...secret,
      ...utf8.encode(address.host.toLowerCase()),
    ]).substring(0, 32);
    return {
      'x-hwid': id,
      'x-device-id': id,
      'x-device-os': system,
      'x-ver-os': ?release,
    };
  }
}

/// Minted on first use and never exported.
Future<Result<List<int>>> loadDeviceSecret(SecureStore store) async {
  final Map<String, Object?> entries;
  switch (await store.load()) {
    case Failure(:final failure):
      return Result.failure(failure);
    case Success(:final value):
      entries = value;
  }
  if (entries[_secretKey] case final String kept) {
    try {
      final secret = base64.decode(kept);
      if (secret.length == _secretLength) return Result.success(secret);
    } on FormatException catch (error, stackTrace) {
      _logger.warning('The device secret is unreadable', error, stackTrace);
    }
  }

  final random = Random.secure();
  final secret = [for (var i = 0; i < _secretLength; i++) random.nextInt(256)];
  final saved = await store.save({
    ...entries,
    _secretKey: base64.encode(secret),
  });
  return switch (saved) {
    Failure(:final failure) => Result.failure(failure),
    Success() => Result.success(secret),
  };
}
