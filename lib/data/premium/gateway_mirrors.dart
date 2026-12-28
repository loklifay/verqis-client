import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

import '../config/json_read.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../storage/secure_store.dart';
import 'gateway_identity.dart';

const AppLogger _logger = AppLogger('premium');

const Duration _listTimeout = Duration(seconds: 5);
const Duration _healthTimeout = Duration(seconds: 3);

const int _maxListBytes = 1 << 20;

/// A list younger than this is not asked for again.
const Duration listFreshFor = Duration(hours: 24);

/// The service's own list for a country first, then the shared one. The
/// original names the first by Base64URL of its words, unpadded.
List<String> mirrorListNames({String? service, String? country}) => [
  if (service != null && service.isNotEmpty)
    '${base64Url.encode(utf8.encode('endpoints-$service-${country ?? ''}')).replaceAll('=', '')}.json',
  'endpoints.json',
];

/// Base64 of AES-256-CBC under the first 32 bytes of SHA-512 of the gateway's
/// PEM, the next 16 its IV. The clear text is a JSON array of addresses.
/// Null on anything else, and only `https` addresses are taken.
List<Uri>? openMirrorList(String body, String publicKeyPem) {
  try {
    final digest = SHA512Digest().process(
      Uint8List.fromList(utf8.encode(publicKeyPem.trim())),
    );
    final cipher =
        PaddedBlockCipherImpl(PKCS7Padding(), CBCBlockCipher(AESEngine()))
          ..init(
            false,
            PaddedBlockCipherParameters<CipherParameters, CipherParameters>(
              ParametersWithIV<KeyParameter>(
                KeyParameter(Uint8List.sublistView(digest, 0, 32)),
                Uint8List.sublistView(digest, 32, 48),
              ),
              null,
            ),
          );
    final clear = cipher.process(base64.decode(body.trim()));
    final list = jsonDecode(utf8.decode(clear));
    if (list is! List) return null;
    return [
      for (final entry in list)
        if (entry is String)
          if (Uri.tryParse(entry) case final uri?
              when uri.scheme == 'https' && uri.host.isNotEmpty)
            uri.path.endsWith('/') ? uri : uri.replace(path: '${uri.path}/'),
    ];
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  } on StateError {
    return null;
  }
}

/// The body of [url], or null for anything but a 200 within [timeout].
typedef MirrorFetch = Future<String?> Function(Uri url, Duration timeout);

/// Whether [base] answers its health check within [timeout].
typedef MirrorHealth = Future<bool> Function(Uri base, Duration timeout);

/// The other ways to the gateway where it is cut off: mirrors that forward
/// the same sealed request.
abstract interface class GatewayMirrors {
  /// Every known mirror, those that answered a health check first in the
  /// order they answered.
  Future<List<Uri>> candidates({String? service, String? country});

  /// The address that answered last time, the gateway's own or a mirror.
  Future<Uri?> preferred();

  Future<void> prefer(Uri address);

  /// Drops [address] as the preferred one, unless another took its place.
  Future<void> forget(Uri address);
}

/// Lists are kept encrypted as they came, with the time they came: a list
/// whose storages are all cut off is still better than none.
final class StoredGatewayMirrors implements GatewayMirrors {
  StoredGatewayMirrors(
    this._store, {
    required this._identity,
    MirrorFetch? fetch,
    MirrorHealth? health,
    DateTime Function()? now,
  }) : _fetch = fetch ?? _ioMirrorFetch,
       _health = health ?? _ioMirrorHealth,
       _now = now ?? DateTime.now;

  final Future<SecureStore> Function() _store;
  final MirrorFetch _fetch;
  final MirrorHealth _health;
  final DateTime Function() _now;
  final GatewayIdentity _identity;

  /// Every read-change-write of the file, one after another.
  Future<void> _edits = Future.value();
  final Map<String, Future<List<Uri>?>> _renewing = {};

  @override
  Future<List<Uri>> candidates({String? service, String? country}) async {
    final mirrors = await _list(service: service, country: country);
    if (mirrors.isEmpty) return const [];
    final answered = <Uri>[];
    final first = Completer<void>();
    var left = mirrors.length;
    for (final mirror in mirrors) {
      unawaited(
        _health(mirror.resolve('lmbd-health'), _healthTimeout)
            .then(
              (healthy) => healthy,
              onError: (Object error) {
                _logger.warning('A mirror health check broke', error);
                return false;
              },
            )
            .then((healthy) {
              if (healthy) answered.add(mirror);
              if ((healthy || --left == 0) && !first.isCompleted) {
                first.complete();
              }
            }),
      );
    }
    await first.future;
    return [
      ...answered,
      for (final mirror in mirrors)
        if (!answered.contains(mirror)) mirror,
    ];
  }

  @override
  Future<Uri?> preferred() async => switch (readString(await _load(), _route)) {
    final String route => Uri.tryParse(route),
    null => null,
  };

  @override
  Future<void> prefer(Uri address) => _edit(
    (document) => readString(document, _route) == '$address'
        ? null
        : {...document, _route: '$address'},
  );

  @override
  Future<void> forget(Uri address) => _edit(
    (document) => readString(document, _route) == '$address'
        ? ({...document}..remove(_route))
        : null,
  );

  /// A stale list serves at once while a fresh one is asked for behind it.
  Future<List<Uri>> _list({String? service, String? country}) async {
    final key = '${service ?? ''}/${country ?? ''}';
    final kept = readObject(readObject(await _load(), _lists), key);
    final keptBody = readString(kept, _body);
    final keptAt = DateTime.tryParse(readString(kept, _at) ?? '');
    final keptList = keptBody == null
        ? null
        : openMirrorList(keptBody, _identity.publicKeyPem);
    if (keptList != null && keptList.isNotEmpty) {
      if (keptAt == null || _now().difference(keptAt) >= listFreshFor) {
        unawaited(_renew(key, service: service, country: country));
      }
      return keptList;
    }
    return await _renew(key, service: service, country: country) ?? const [];
  }

  Future<List<Uri>?> _renew(
    String key, {
    String? service,
    String? country,
  }) => _renewing[key] ??= () async {
    try {
      for (final name in mirrorListNames(service: service, country: country)) {
        final fetched = await _race(name);
        if (fetched == null) continue;
        await _edit(
          (document) => {
            ...document,
            _lists: {
              ...readObject(document, _lists),
              key: {_body: fetched.body, _at: _now().toUtc().toIso8601String()},
            },
          },
        );
        return fetched.mirrors;
      }
      _logger.info('No storage gave a mirror list');
      return null;
    } finally {
      unawaited(_renewing.remove(key));
    }
  }();

  /// Every storage at once, the first list that opens wins.
  Future<({String body, List<Uri> mirrors})?> _race(String name) {
    final won = Completer<({String body, List<Uri> mirrors})?>();
    var left = _identity.storages.length;
    if (left == 0) return Future.value();
    for (final storage in _identity.storages) {
      unawaited(
        () async {
              final url = Uri.tryParse(storage)?.resolve(name);
              return url == null ? null : await _fetch(url, _listTimeout);
            }()
            .then<String?>(
              (body) => body,
              onError: (Object error) {
                _logger.warning('A mirror list fetch broke', error);
                return null;
              },
            )
            .then((body) {
              final mirrors = body == null
                  ? null
                  : openMirrorList(body, _identity.publicKeyPem);
              if (won.isCompleted) return;
              if (body != null && mirrors != null && mirrors.isNotEmpty) {
                won.complete((body: body, mirrors: mirrors));
              } else if (--left == 0) {
                won.complete(null);
              }
            }),
      );
    }
    return won.future;
  }

  /// [change] null leaves the file as it is.
  Future<void> _edit(
    Map<String, Object?>? Function(Map<String, Object?> document) change,
  ) {
    final edited = _edits.then((_) async {
      final changed = change(await _load());
      if (changed != null) await _save(changed);
    });
    _edits = edited.then((_) {}, onError: (Object _) {});
    return edited;
  }

  Future<Map<String, Object?>> _load() async =>
      switch (await (await _store()).load()) {
        Success(:final value) => value,
        Failure(:final failure) => () {
          _logger.failure('The mirror lists were not read', failure);
          return const <String, Object?>{};
        }(),
      };

  Future<void> _save(Map<String, Object?> document) async {
    final saved = await (await _store()).save(document);
    if (saved case Failure(:final failure)) {
      _logger.failure('The mirror lists were not kept', failure);
    }
  }
}

const String _lists = 'lists';
const String _body = 'body';
const String _at = 'at';
const String _route = 'route';

Future<String?> _ioMirrorFetch(Uri url, Duration timeout) async {
  final client = HttpClient()
    ..connectionTimeout = timeout
    ..findProxy = (_) => 'DIRECT';
  try {
    return await () async {
      final request = await client.getUrl(url);
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        return null;
      }
      final bytes = <int>[];
      await for (final chunk in response) {
        bytes.addAll(chunk);
        if (bytes.length > _maxListBytes) return null;
      }
      return utf8.decode(bytes);
    }().timeout(timeout);
  } on IOException {
    return null;
  } on TimeoutException {
    return null;
  } on FormatException {
    return null;
  } finally {
    client.close(force: true);
  }
}

Future<bool> _ioMirrorHealth(Uri url, Duration timeout) async {
  final client = HttpClient()
    ..connectionTimeout = timeout
    ..findProxy = (_) => 'DIRECT';
  try {
    return await () async {
      final response = await (await client.getUrl(url)).close();
      await response.drain<void>();
      return response.statusCode == HttpStatus.ok;
    }().timeout(timeout);
  } on IOException {
    return false;
  } on TimeoutException {
    return false;
  } finally {
    client.close(force: true);
  }
}
