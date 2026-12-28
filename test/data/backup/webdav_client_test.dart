import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/backup/backup_codec.dart';
import 'package:verqis_client/data/backup/webdav_account.dart';

import 'package:verqis_client/data/backup/webdav_client.dart';

import 'throwaway_certificates.dart';

final Uint8List _backup = Uint8List.fromList(utf8.encode('VERQISBK'));

/// A WebDAV folder as Nextcloud and Apache answer: `MKCOL` on one is a 405.
final class FakeWebDav {
  late final HttpServer _server;
  bool _secure = false;

  final Map<String, List<int>> files = <String, List<int>>{};
  final Map<String, DateTime> written = <String, DateTime>{};
  final Set<String> folders = <String>{'/dav/'};

  /// What every request has to present, or null for a server that asks nothing.
  String? expectedAuthorization;

  /// Answers every request of this method with this status instead.
  final Map<String, int> statusOf = <String, int>{};

  bool speaksDav = true;

  /// Closes the socket under the request, which is what a dropped link does.
  bool drops = false;

  /// How long the server takes over each piece of a body.
  Duration? pace;

  /// Takes a request and never answers it.
  bool silent = false;

  /// Every request that reached the server.
  int requests = 0;

  Uri get folder => Uri.parse(
    '${_secure ? 'https' : 'http'}://${_server.address.host}:${_server.port}'
    '/dav/',
  );

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen(_answer);
  }

  /// The same folder behind TLS, with a certificate nobody vouches for.
  Future<void> startSecure({
    required String certificate,
    required String key,
    int port = 0,
  }) async {
    _secure = true;
    final context = SecurityContext()
      ..useCertificateChainBytes(utf8.encode(certificate))
      ..usePrivateKeyBytes(utf8.encode(key));
    _server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      port,
      context,
    );
    _server.listen(_answer);
  }

  int get port => _server.port;

  Future<void> stop() => _server.close(force: true);

  Future<void> _answer(HttpRequest request) async {
    requests++;
    final response = request.response;
    final received = BytesBuilder(copy: false);
    await for (final chunk in request) {
      received.add(chunk);
      if (pace case final Duration wait) await Future<void>.delayed(wait);
    }
    if (silent) return;
    final body = received.takeBytes();
    if (drops) {
      final socket = await response.detachSocket(writeHeaders: false);
      socket.destroy();
      return;
    }

    final path = request.uri.path;
    final status = statusOf[request.method];
    if (status != null) {
      response.statusCode = status;
    } else if (expectedAuthorization != null &&
        request.headers.value(HttpHeaders.authorizationHeader) !=
            expectedAuthorization) {
      response.statusCode = HttpStatus.unauthorized;
    } else {
      switch (request.method) {
        case 'OPTIONS':
          if (speaksDav) response.headers.set('DAV', '1, 2');
        case 'MKCOL':
          final parent = path.substring(
            0,
            path.lastIndexOf('/', path.length - 2) + 1,
          );
          if (folders.contains(path)) {
            response.statusCode = HttpStatus.methodNotAllowed;
          } else if (!folders.contains(parent)) {
            response.statusCode = HttpStatus.conflict;
          } else {
            folders.add(path);
            response.statusCode = HttpStatus.created;
          }
        case 'PUT':
          files[path] = body;
          written[path] = DateTime.utc(2026, 9, 24, 15, 40, 12);
          response.statusCode = HttpStatus.created;
        case 'PROPFIND':
          final when = written[path];
          if (when == null) {
            response.statusCode = HttpStatus.notFound;
          } else {
            response.statusCode = HttpStatus.multiStatus;
            response.write(
              '<?xml version="1.0"?><d:multistatus xmlns:d="DAV:"><d:response>'
              '<d:href>$path</d:href><d:propstat><d:prop><d:getlastmodified>'
              '${HttpDate.format(when)}</d:getlastmodified></d:prop>'
              '<d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>'
              '</d:multistatus>',
            );
          }
        case 'GET':
          final file = files[path];
          if (file == null) {
            response.statusCode = HttpStatus.notFound;
          } else {
            await _send(response, file);
          }
      }
    }
    await response.close();
  }

  Future<void> _send(HttpResponse response, List<int> file) async {
    final wait = pace;
    if (wait == null) return response.add(file);
    const piece = 64 * 1024;
    for (var start = 0; start < file.length; start += piece) {
      response.add(file.sublist(start, math.min(start + piece, file.length)));
      await response.flush();
      await Future<void>.delayed(wait);
    }
  }
}

void main() {
  late FakeWebDav storage;
  late HttpWebDavClient client;

  WebDavAccount accountOf(Uri folder, {String password = 'секрет'}) =>
      WebDavAccount(folder: folder, user: 'anna', password: password);

  AppFailure? failureOf(Result<Object?> result) => switch (result) {
    Failure(:final failure) => failure,
    Success() => null,
  };

  setUp(() async {
    storage = FakeWebDav();
    await storage.start();
    storage.expectedAuthorization =
        'Basic ${base64.encode(utf8.encode('anna:секрет'))}';
    client = HttpWebDavClient(silenceTimeout: const Duration(seconds: 5));
  });

  tearDown(() => storage.stop());

  group('the check', () {
    test('passes and makes the folder the backup goes into', () async {
      final checked = await client.check(accountOf(storage.folder));

      expect(checked, isA<Success<void>>());
      expect(storage.folders, contains('/dav/Verqis/'));
    });

    test('names a wrong password', () async {
      final checked = await client.check(
        accountOf(storage.folder, password: 'не тот'),
      );

      expect(
        failureOf(checked),
        const WebDavFailure(WebDavFailureReason.unauthorized),
      );
    });

    test('tells a server that is not WebDAV apart', () async {
      storage.speaksDav = false;

      expect(
        failureOf(await client.check(accountOf(storage.folder))),
        const WebDavFailure(WebDavFailureReason.notWebDav),
      );
    });

    test('names a folder that is not there', () async {
      final missing = storage.folder.resolve('nowhere/');

      expect(
        failureOf(await client.check(accountOf(missing))),
        const WebDavFailure(WebDavFailureReason.folderMissing),
      );
    });

    test('does not follow a redirect', () async {
      storage.statusOf['OPTIONS'] = HttpStatus.movedPermanently;

      expect(
        failureOf(await client.check(accountOf(storage.folder))),
        const WebDavFailure(WebDavFailureReason.refused),
      );
    });

    test('calls a broken connection unreachable', () async {
      storage.drops = true;

      expect(
        failureOf(await client.check(accountOf(storage.folder))),
        const WebDavFailure(WebDavFailureReason.unreachable),
      );
    });
  });

  group('the file', () {
    test('comes back byte for byte as it was uploaded', () async {
      final account = accountOf(storage.folder);
      final backup = Uint8List.fromList([
        0x56,
        0x45,
        0x52,
        0,
        0xFF,
        0x1F,
        0x8B,
      ]);

      await client.upload(account, backup);

      expect(storage.files.keys, ['/dav/Verqis/verqis.backup']);
      expect(
        await client.download(account),
        isA<Success<Uint8List>>().having(
          (success) => success.value,
          'value',
          backup,
        ),
      );
    });

    test('that was never uploaded is told apart from a failure', () async {
      expect(
        failureOf(await client.download(accountOf(storage.folder))),
        const WebDavFailure(WebDavFailureReason.noBackup),
      );
    });

    test('too large to restore does not replace the one stored', () async {
      final account = accountOf(storage.folder);
      final largest = Uint8List(backupMaxBytes);
      expect(await client.upload(account, largest), isA<Success<void>>());
      final puts = storage.requests;

      expect(
        failureOf(await client.upload(account, Uint8List(backupMaxBytes + 1))),
        const WebDavFailure(WebDavFailureReason.tooLarge),
      );

      expect(storage.requests, puts);
      expect(
        storage.files['/dav/Verqis/verqis.backup'],
        hasLength(largest.length),
      );
      expect(await client.download(account), isA<Success<Uint8List>>());
    });

    test('that does not fit is named', () async {
      storage.statusOf['PUT'] = HttpStatus.insufficientStorage;

      expect(
        failureOf(await client.upload(accountOf(storage.folder), _backup)),
        const WebDavFailure(WebDavFailureReason.full),
      );
    });
  });

  group('the date of the last upload', () {
    test('is none before anything was uploaded', () async {
      expect(
        await client.lastUpload(accountOf(storage.folder)),
        isA<Success<DateTime?>>().having(
          (success) => success.value,
          'value',
          isNull,
        ),
      );
    });

    test('is the one the storage wrote the file at', () async {
      final account = accountOf(storage.folder);
      await client.upload(account, _backup);

      expect(
        await client.lastUpload(account),
        isA<Success<DateTime?>>().having(
          (success) => success.value,
          'value',
          DateTime.utc(2026, 9, 24, 15, 40, 12),
        ),
      );
    });

    test('is read whatever prefix the namespace was given', () {
      for (final element in ['D:getlastmodified', 'lp1:getlastmodified']) {
        expect(
          lastModifiedOf(
            '<$element xmlns:lp1="DAV:">Thu, 24 Sep 2026 15:40:12 GMT'
            '</$element>',
          ),
          DateTime.utc(2026, 9, 24, 15, 40, 12),
          reason: element,
        );
      }
      expect(
        lastModifiedOf('<d:getlastmodified>yesterday</d:getlastmodified>'),
        isNull,
      );
    });
  });

  group('a certificate the system does not vouch for', () {
    late FakeWebDav secure;

    String fingerprintOf(String pem) => certificateFingerprint(
      base64.decode(
        pem.split('\n').where((line) => !line.startsWith('-----')).join(),
      ),
    );

    setUp(() async {
      secure = FakeWebDav()
        ..expectedAuthorization = storage.expectedAuthorization;
      await secure.startSecure(certificate: firstCertificate, key: firstKey);
    });

    tearDown(() => secure.stop());

    test('is refused, and its fingerprint is named', () async {
      expect(
        failureOf(await client.check(accountOf(secure.folder))),
        WebDavFailure(
          WebDavFailureReason.untrusted,
          certificate: fingerprintOf(firstCertificate),
        ),
      );
    });

    test('is taken once its fingerprint was confirmed', () async {
      final account = accountOf(secure.folder)
          .withCertificate(fingerprintOf(firstCertificate));

      expect(await client.check(account), isA<Success<void>>());
    });

    test('that was replaced is told apart from one never seen', () async {
      final account = accountOf(secure.folder)
          .withCertificate(fingerprintOf(firstCertificate));
      final port = secure.port;
      await secure.stop();
      secure = FakeWebDav()
        ..expectedAuthorization = storage.expectedAuthorization;
      await secure.startSecure(
        certificate: secondCertificate,
        key: secondKey,
        port: port,
      );

      expect(
        failureOf(await client.check(account)),
        WebDavFailure(
          WebDavFailureReason.certificateChanged,
          certificate: fingerprintOf(secondCertificate),
        ),
      );
    });
  });

  group('a slow link', () {
    const silence = Duration(seconds: 1);

    setUp(() => client = HttpWebDavClient(silenceTimeout: silence));

    test('carries a copy for as long as something moves', () async {
      storage.pace = const Duration(milliseconds: 25);
      final large = Uint8List(8 * 1024 * 1024);
      final taken = Stopwatch()..start();

      final uploaded = await client.upload(accountOf(storage.folder), large);

      expect(uploaded, isA<Success<void>>());
      expect(taken.elapsed, greaterThan(silence));
      expect(storage.files.values.single, hasLength(large.length));
    }, skip: Platform.isWindows ? null : 'loopback buffers the whole copy');

    test('brings a copy for as long as something moves', () async {
      final large = Uint8List(8 * 1024 * 1024);
      await client.upload(accountOf(storage.folder), large);
      storage.pace = const Duration(milliseconds: 15);
      final taken = Stopwatch()..start();

      final downloaded = await client.download(accountOf(storage.folder));

      expect(taken.elapsed, greaterThan(silence));
      expect(
        downloaded,
        isA<Success<Uint8List>>().having(
          (result) => result.value,
          'copy',
          hasLength(large.length),
        ),
      );
    });

    test('is given up on once nothing does', () async {
      storage.silent = true;

      expect(
        failureOf(await client.upload(accountOf(storage.folder), _backup)),
        const WebDavFailure(WebDavFailureReason.unreachable),
      );
    });
  });

  group('a storage in the LAN that does not answer', () {
    final lan = Uri.parse('http://192.168.0.1:9/dav/');

    HttpWebDavClient asking({required bool granted}) => HttpWebDavClient(
      connectTimeout: const Duration(milliseconds: 1),
      localNetworkGranted: () async => granted,
    );

    test('is the permission the system withheld', () async {
      expect(
        failureOf(await asking(granted: false).check(accountOf(lan))),
        const WebDavFailure(WebDavFailureReason.localNetworkDenied),
      );
    });

    test('is unreachable once the permission is there', () async {
      expect(
        failureOf(await asking(granted: true).check(accountOf(lan))),
        const WebDavFailure(WebDavFailureReason.unreachable),
      );
    });
  });

  group('plain HTTP', () {
    HttpWebDavClient resolving(List<String> addresses) => HttpWebDavClient(
      silenceTimeout: const Duration(seconds: 5),
      lookup: (host) async => [
        for (final address in addresses) InternetAddress(address),
      ],
    );

    Uri named() => Uri.parse('http://storage.lan:${storage.port}/dav/');

    test('goes to the local address the name was found at', () async {
      final checked = await resolving(const ['127.0.0.1'])
          .check(accountOf(named()));

      expect(checked, isA<Success<void>>());
      expect(storage.requests, greaterThan(0));
    });

    test(
      'sends nothing to a name with an address outside the local network',
      () async {
        final checked = await resolving(const ['127.0.0.1', '203.0.113.9'])
            .check(accountOf(named()));

        expect(
          failureOf(checked),
          const WebDavFailure(WebDavFailureReason.insecure),
        );
        expect(storage.requests, 0);
      },
    );

    test(
      'a name that does not resolve is unreachable, not let through',
      () async {
        final unresolved = HttpWebDavClient(
          silenceTimeout: const Duration(seconds: 5),
          lookup: (host) async => throw const SocketException('no such host'),
        );

        expect(
          failureOf(await unresolved.check(accountOf(named()))),
          const WebDavFailure(WebDavFailureReason.unreachable),
        );
        expect(storage.requests, 0);
      },
    );

    test('is refused to an address outside the local network', () async {
      final public = Uri.parse('http://203.0.113.9/dav/');

      expect(
        failureOf(await client.check(accountOf(public))),
        const WebDavFailure(WebDavFailureReason.insecure),
      );
    });
  });
}
