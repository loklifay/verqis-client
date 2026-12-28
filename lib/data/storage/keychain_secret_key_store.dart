import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/logging/app_logger.dart';
import 'secure_store.dart';

const AppLogger _logger = AppLogger('storage');

final class KeychainSecretKeyStore implements SecretKeyStore {
  const KeychainSecretKeyStore([this._storage = const FlutterSecureStorage()]);

  static const String _keyName = 'amnezia.storage.key';

  final FlutterSecureStorage _storage;

  @override
  Future<SecretKeyAnswer> read() async {
    final String? encoded;
    try {
      encoded = await _storage.read(key: _keyName);
    } on PlatformException catch (error) {
      _logger.error('Keychain is unavailable', error);
      return _whatBecameOfIt(SecretKeyUnavailable(detail: error.code));
    } on MissingPluginException catch (error) {
      _logger.error('Keychain plugin is missing on this platform', error);
      return const SecretKeyUnavailable();
    }
    if (encoded == null || encoded.isEmpty) {
      return _whatBecameOfIt(const SecretKeyAbsent());
    }
    try {
      return SecretKeyFound(base64.decode(encoded));
    } on FormatException catch (error) {
      _logger.error('Keychain holds a value that is not a key', error);
      return const SecretKeyLost();
    }
  }

  @override
  Future<bool> write(List<int> key) async {
    try {
      await _storage.write(key: _keyName, value: base64.encode(key));
      return true;
    } on PlatformException catch (error) {
      _logger.error('Keychain refused the key', error);
      return false;
    } on MissingPluginException catch (error) {
      _logger.error('Keychain plugin is missing on this platform', error);
      return false;
    }
  }

  @override
  Future<bool> delete() async {
    try {
      await _storage.delete(key: _keyName);
      return true;
    } on PlatformException catch (error) {
      _logger.error('Keychain kept the key it was asked to drop', error);
      return false;
    } on MissingPluginException catch (error) {
      _logger.error('Keychain plugin is missing on this platform', error);
      return false;
    }
  }

  /// Only Android's `checkUpgradeStatus` tells a lost key from a first run or a
  /// locked store. Elsewhere [otherwise] stands.
  Future<SecretKeyAnswer> _whatBecameOfIt(SecretKeyAnswer otherwise) async {
    final SecureStorageUpgradeStatus status;
    try {
      status = await _storage.checkUpgradeStatus();
    } on PlatformException catch (error) {
      _logger.warning('Keychain would not say what became of the key', error);
      return otherwise;
    }
    if (status.hasDataLoss) {
      _logger.error('The keychain lost the storage key: $status');
      return const SecretKeyLost();
    }
    return status.state == SecureStorageUpgradeState.unknown
        ? const SecretKeyUnavailable()
        : otherwise;
  }
}
