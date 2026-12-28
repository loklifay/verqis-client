import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../../core/errors.dart';
import '../../core/result.dart';
import '../config/saved_xray_sets.dart';
import '../storage/secure_store.dart';

/// Keys of the passphrase envelope earlier builds wrapped the JSON document in.
/// Read, never written.
abstract final class BackupKeys {
  static const String envelope = 'amnezia_backup';
  static const String salt = 'salt';
  static const String nonce = 'nonce';
  static const String mac = 'mac';
  static const String data = 'data';
  static const String iterations = 'iterations';
}

const String backupFileExtension = 'backup';

/// The largest backup file read or written: what one stores, one restores.
const int backupMaxBytes = 8 * 1024 * 1024;

/// `VERQISBK`, then the format version and the flags. The flat settings
/// document follows as gzip, sealed with AES-GCM when there is a passphrase.
/// Everything before the cipher text is its associated data.
const List<int> _magic = <int>[0x56, 0x45, 0x52, 0x51, 0x49, 0x53, 0x42, 0x4B];
const int _formatVersion = 1;
const int _sealedFlag = 0x01;

const int _saltLength = 16;
const int _nonceLength = 12;
const int _macLength = 16;
const int _plainHeader = 10;
const int _sealedPrefix = _plainHeader + 4 + _saltLength;
const int _sealedHeader = _sealedPrefix + _nonceLength + _macLength;

const int _iterations = 210000;

/// What a file may name: a count past these is not one this format wrote,
/// and would hold a CPU for minutes before the passphrase is even tried.
const int _minIterations = 100000;
const int _maxIterations = 1000000;

/// The document a file unpacks to, bounded as it unpacks: a few kilobytes
/// of gzip can stand for gigabytes.
const int _maxUnpackedBytes = 64 * 1024 * 1024;

/// Past this many bytes, a document is packed or a file opened on an isolate
/// of its own.
const int _apartFrom = 64 * 1024;

/// PBKDF2 holds a CPU for far longer than a frame, so a passphrase is applied
/// on another isolate. A document past what [BackupFile] unpacks is refused:
/// it would make a file nothing restores.
Future<Result<Uint8List>> sealBackup(
  Map<String, Object?> entries, {
  String passphrase = '',
}) async => passphrase.isEmpty && _encodesHere(entries)
    ? await _seal(entries, passphrase)
    : await Isolate.run(() => _seal(entries, passphrase));

/// Whether [entries] come to about [_apartFrom] at most, walked no further.
bool _encodesHere(Map<String, Object?> entries) {
  var left = _apartFrom;
  bool fits(Object? value) {
    left -= value is String ? value.length : 1;
    return left >= 0 &&
        switch (value) {
          final Map<Object?, Object?> map =>
            map.keys.every(fits) && map.values.every(fits),
          final Iterable<Object?> list => list.every(fits),
          _ => true,
        };
  }

  return fits(entries);
}

Future<Result<Uint8List>> _seal(
  Map<String, Object?> entries,
  String passphrase,
) async {
  final Uint8List packed;
  try {
    packed = _pack(entries);
  } on _TooLarge {
    return const Result.failure(FileFailure(FileFailureReason.tooLarge));
  }
  if (passphrase.isEmpty) {
    return Result.success((_header(sealed: false)..add(packed)).toBytes());
  }
  final header = _header(sealed: true);
  final salt = _random(_saltLength);
  header
    ..add(_uint32(_iterations))
    ..add(salt);
  final associated = header.toBytes();
  final box = await AesGcm.with256bits().encrypt(
    packed,
    secretKey: await _deriveKey(passphrase, salt),
    aad: associated,
  );
  return Result.success(
    (BytesBuilder()
          ..add(associated)
          ..add(box.nonce)
          ..add(box.mac.bytes)
          ..add(box.cipherText))
        .toBytes(),
  );
}

/// [entries] as gzipped JSON, encoded piece by piece so the bound trips before
/// the whole text is built.
Uint8List _pack(Map<String, Object?> entries) {
  final packed = _Collected();
  JsonUtf8Encoder(null, null, _encodeStep)
      .startChunkedConversion(
        _Bounded(gzip.encoder.startChunkedConversion(packed)),
      )
      .add(entries);
  return packed.bytes.takeBytes();
}

const int _encodeStep = 64 * 1024;

BytesBuilder _header({required bool sealed}) => BytesBuilder()
  ..add(_magic)
  ..addByte(_formatVersion)
  ..addByte(sealed ? _sealedFlag : 0);

/// The original's flat `SecureQSettings` document, which it restores as is.
String encodeCompatibleBackup(Map<String, Object?> entries) =>
    const JsonEncoder.withIndent('  ').convert(_packLists(entries));

/// The original keeps `Servers/serversList` and `Xray/savedConfigs` as a
/// `QByteArray` of JSON text, so its backup carries each list as a JSON
/// *string*, not a nested array. Verqis stores nested arrays.
const List<String> _listsAsText = <String>[
  StorageKeys.serversList,
  savedXraySetsKey,
];

Map<String, Object?> _packLists(Map<String, Object?> entries) => {
  ...entries,
  for (final key in _listsAsText)
    if (entries[key] case final List<Object?> list) key: jsonEncode(list),
};

/// A string that is not JSON is left as it is, so restore finds no list.
Map<String, Object?> _unpackLists(Map<String, Object?> entries) => {
  ...entries,
  for (final key in _listsAsText)
    if (entries[key] case final String text)
      if (_listIn(text) case final List<Object?> list) key: list,
};

List<Object?>? _listIn(String text) {
  try {
    return switch (jsonDecode(text)) {
      final List<Object?> list => list,
      _ => null,
    };
  } on FormatException {
    return null;
  }
}

bool _isOurs(Uint8List bytes) {
  if (bytes.length < _plainHeader) return false;
  for (var index = 0; index < _magic.length; index++) {
    if (bytes[index] != _magic[index]) return false;
  }
  return true;
}

bool _isSealed(Uint8List bytes) =>
    _isOurs(bytes) && bytes[_magic.length + 1] & _sealedFlag != 0;

/// A picked or received file, decoded once however often it is asked about.
final class BackupFile {
  const BackupFile._ours(Uint8List this._bytes) : _document = null;

  const BackupFile._json(this._document) : _bytes = null;

  final Uint8List? _bytes;

  /// The JSON of an earlier build or of the original, null for neither.
  final Map<String, Object?>? _document;

  static Future<BackupFile> read(Uint8List bytes) async {
    if (_isOurs(bytes)) return BackupFile._ours(bytes);
    if (!_startsObject(bytes)) return const BackupFile._json(null);
    return BackupFile._json(
      bytes.length < _apartFrom
          ? _readDocument(bytes)
          : await Isolate.run(() => _readDocument(bytes)),
    );
  }

  /// Whether this is a settings backup, ours or the original's. A server
  /// configuration may be a JSON object too.
  bool get recognized =>
      _bytes != null ||
      _inEnvelope ||
      (_document?.containsKey(StorageKeys.serversList) ?? false);

  bool get needsPassphrase => switch (_bytes) {
    final bytes? => _isSealed(bytes),
    null => _inEnvelope,
  };

  bool get _inEnvelope => _document?.containsKey(BackupKeys.envelope) ?? false;

  /// A wrong passphrase is told apart from a broken file, and a file of a later
  /// format from both.
  Future<Result<Map<String, Object?>>> open({String passphrase = ''}) async {
    if (_bytes case final bytes?) return _openOurs(bytes, passphrase);
    final document = _document;
    if (document == null) return _broken;
    return _inEnvelope
        ? _openEnvelope(document, passphrase)
        : Result.success(document);
  }
}

/// Spares a long list of links the isolate and the decoding.
bool _startsObject(Uint8List bytes) {
  final marked =
      bytes.length >= _byteOrderMark.length &&
      _byteOrderMark.indexed.every((mark) => bytes[mark.$1] == mark.$2);
  for (final byte in bytes.skip(marked ? _byteOrderMark.length : 0)) {
    if (!_jsonBlanks.contains(byte)) return byte == _openingBrace;
  }
  return false;
}

const List<int> _byteOrderMark = <int>[0xEF, 0xBB, 0xBF];
const List<int> _jsonBlanks = <int>[0x20, 0x09, 0x0A, 0x0D];
const int _openingBrace = 0x7B;

Map<String, Object?>? _readDocument(Uint8List bytes) {
  final document = _decodeJson(utf8.decode(bytes, allowMalformed: true));
  return document == null || document.containsKey(BackupKeys.envelope)
      ? document
      : _unpackLists(document);
}

Future<Result<Map<String, Object?>>> _openOurs(
  Uint8List bytes,
  String passphrase,
) async {
  if (bytes[_magic.length] > _formatVersion) {
    return const Result.failure(
      ConfigFailure(ConfigFailureReason.backupLaterFormat),
    );
  }
  if (!_isSealed(bytes)) {
    final packed = Uint8List.sublistView(bytes, _plainHeader);
    return bytes.length < _apartFrom
        ? _unzip(packed)
        : Isolate.run(() => _unzip(packed));
  }
  if (passphrase.isEmpty) {
    return const Result.failure(
      ConfigFailure(ConfigFailureReason.passphraseRequired),
    );
  }
  if (bytes.length < _sealedHeader) return _broken;

  final associated = Uint8List.sublistView(bytes, 0, _sealedPrefix);
  final iterations = ByteData.sublistView(
    bytes,
    _plainHeader,
    _plainHeader + 4,
  ).getUint32(0);
  final salt = Uint8List.sublistView(bytes, _plainHeader + 4, _sealedPrefix);
  final nonce = Uint8List.sublistView(
    bytes,
    _sealedPrefix,
    _sealedPrefix + _nonceLength,
  );
  final mac = Uint8List.sublistView(
    bytes,
    _sealedPrefix + _nonceLength,
    _sealedHeader,
  );
  final cipherText = Uint8List.sublistView(bytes, _sealedHeader);
  if (!_iterationsAllowed(iterations)) return _broken;
  return Isolate.run(() async {
    final opened = await _decrypt(
      passphrase,
      salt,
      iterations,
      SecretBox(cipherText, nonce: nonce, mac: Mac(mac)),
      associated,
    );
    if (opened == null) {
      return const Result<Map<String, Object?>>.failure(
        ConfigFailure(ConfigFailureReason.passphraseWrong),
      );
    }
    return _unzip(opened);
  });
}

bool _iterationsAllowed(int iterations) =>
    iterations >= _minIterations && iterations <= _maxIterations;

Future<Uint8List?> _decrypt(
  String passphrase,
  List<int> salt,
  int iterations,
  SecretBox box,
  List<int> associated,
) async {
  try {
    final clear = await AesGcm.with256bits().decrypt(
      box,
      secretKey: await _deriveKey(passphrase, salt, iterations: iterations),
      aad: associated,
    );
    return Uint8List.fromList(clear);
  } on SecretBoxAuthenticationError {
    return null;
  }
}

Result<Map<String, Object?>> _unzip(Uint8List packed) {
  final unpacked = _Collected();
  try {
    final input = gzip.decoder.startChunkedConversion(_Bounded(unpacked));
    // Fed in pieces, so the bound trips before the next piece unpacks.
    for (var start = 0; start < packed.length; start += _unzipStep) {
      final end = start + _unzipStep;
      input.add(
        Uint8List.sublistView(
          packed,
          start,
          end < packed.length ? end : packed.length,
        ),
      );
    }
    input.close();
  } on _TooLarge {
    return const Result.failure(FileFailure(FileFailureReason.tooLarge));
  } on FormatException {
    return _broken;
  }
  final entries = _decodeJson(
    utf8.decode(unpacked.bytes.takeBytes(), allowMalformed: true),
  );
  return entries == null ? _broken : Result.success(entries);
}

const int _unzipStep = 16 * 1024;

final class _Collected implements Sink<List<int>> {
  final BytesBuilder bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> chunk) => bytes.add(chunk);

  @override
  void close() {}
}

/// Throws [_TooLarge] past [_maxUnpackedBytes].
final class _Bounded implements Sink<List<int>> {
  _Bounded(this._next);

  final Sink<List<int>> _next;
  int _passed = 0;

  @override
  void add(List<int> chunk) {
    _passed += chunk.length;
    if (_passed > _maxUnpackedBytes) throw const _TooLarge();
    _next.add(chunk);
  }

  @override
  void close() => _next.close();
}

final class _TooLarge implements Exception {
  const _TooLarge();
}

/// The passphrase envelope of earlier builds.
Future<Result<Map<String, Object?>>> _openEnvelope(
  Map<String, Object?> document,
  String passphrase,
) async {
  if (passphrase.isEmpty) {
    return const Result.failure(
      ConfigFailure(ConfigFailureReason.passphraseRequired),
    );
  }
  final iterations = switch (document[BackupKeys.iterations]) {
    final int named => named,
    _ => _iterations,
  };
  if (!_iterationsAllowed(iterations)) return _broken;
  return Isolate.run(() async {
    final Uint8List salt;
    final SecretBox box;
    try {
      salt = base64.decode(_text(document, BackupKeys.salt));
      box = SecretBox(
        base64.decode(_text(document, BackupKeys.data)),
        nonce: base64.decode(_text(document, BackupKeys.nonce)),
        mac: Mac(base64.decode(_text(document, BackupKeys.mac))),
      );
    } on FormatException {
      return _broken;
    }
    final clear = await _decrypt(
      passphrase,
      salt,
      iterations,
      box,
      const <int>[],
    );
    if (clear == null) {
      return const Result<Map<String, Object?>>.failure(
        ConfigFailure(ConfigFailureReason.passphraseWrong),
      );
    }
    final entries = _decodeJson(utf8.decode(clear, allowMalformed: true));
    return entries == null ? _broken : Result.success(_unpackLists(entries));
  });
}

const Result<Never> _broken = Result.failure(
  ConfigFailure(ConfigFailureReason.backupUnreadable),
);

Future<SecretKey> _deriveKey(
  String passphrase,
  List<int> salt, {
  int iterations = _iterations,
}) => Pbkdf2(
  macAlgorithm: Hmac.sha256(),
  iterations: iterations,
  bits: 256,
).deriveKeyFromPassword(password: passphrase, nonce: salt);

Map<String, Object?>? _decodeJson(String text) {
  try {
    final decoded = jsonDecode(text);
    return decoded is Map<String, Object?> ? decoded : null;
  } on FormatException {
    return null;
  }
}

String _text(Map<String, Object?> json, String key) {
  final value = json[key];
  return value is String ? value : '';
}

Uint8List _uint32(int value) =>
    (ByteData(4)..setUint32(0, value)).buffer.asUint8List();

Uint8List _random(int length) {
  final random = SecretKeyData.random(length: length);
  return Uint8List.fromList(random.bytes);
}
