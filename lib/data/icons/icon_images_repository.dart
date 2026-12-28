import 'dart:convert';
import 'dart:typed_data';

import '../../core/digest.dart';
import '../../core/result.dart';
import '../storage/secure_store.dart';

/// Every key of the document starts so, which is how the backup tells it apart.
const String iconImageKeyPrefix = 'Icons/';

/// Pictures chosen as icons, by the digest a `PictureIcon` names.
final class IconImagesRepository {
  IconImagesRepository(this._store);

  final SecureStore _store;

  Future<Result<Map<String, Uint8List>>> load() async =>
      switch (await _store.load()) {
        Failure(:final failure) => Result.failure(failure),
        Success(:final value) => Result.success(_decode(value)),
      };

  /// Stores [png] and drops every picture outside [keep], or none without it.
  /// Returns the digest.
  Future<Result<String>> put(
    Uint8List png, {
    required Set<String>? keep,
  }) async {
    final Map<String, Object?> current;
    switch (await _store.load()) {
      case Failure(:final failure):
        return Result.failure(failure);
      case Success(:final value):
        current = value;
    }
    final digest = sha256Hex(png);
    final saved = await _store.save({
      for (final MapEntry(:key, :value) in current.entries)
        if (_digestIn(key) case final String stored
            when stored != digest && (keep?.contains(stored) ?? true))
          if (value is String && _bytes(value) != null) key: value,
      '$iconImageKeyPrefix$digest': base64.encode(png),
    });
    return switch (saved) {
      Failure(:final failure) => Result.failure(failure),
      Success() => Result.success(digest),
    };
  }

  /// A value that is not base64 is skipped.
  Map<String, Uint8List> _decode(Map<String, Object?> entries) => {
    for (final MapEntry(:key, :value) in entries.entries)
      if (_digestIn(key) case final String digest when value is String)
        digest: ?_bytes(value),
  };

  static String? _digestIn(String key) => key.startsWith(iconImageKeyPrefix)
      ? key.substring(iconImageKeyPrefix.length)
      : null;
}

Uint8List? _bytes(String value) {
  try {
    return base64.decode(value);
  } on FormatException {
    return null;
  }
}
