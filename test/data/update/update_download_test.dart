import 'dart:io';

import 'package:cryptography/dart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/update/update_download.dart';
import 'package:verqis_client/domain/update/update_release.dart';

final List<int> _apk = List<int>.generate(4096, (index) => index % 251);
final List<int> _large = List<int>.generate(8 << 20, (index) => index % 251);

String _digestOf(List<int> bytes) => const DartSha256()
    .hashSync(bytes)
    .bytes
    .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
    .join();

UpdateFailureReason _reason(Result<File> result) => switch (result) {
  Failure(failure: UpdateFailure(:final reason)) => reason,
  _ => fail('expected an update failure, got $result'),
};

void main() {
  late HttpServer server;
  late Directory into;
  late int requests;
  late List<int> served;
  late int announced;
  late List<String?> ranges;
  late int cutAt;

  UpdateAsset asset({String path = '/verqis.apk', List<int>? bytes}) =>
      UpdateAsset(
        name: 'verqis-2026.11.15+1-arm64-v8a.apk',
        url: Uri.parse('http://${server.address.host}:${server.port}$path'),
        sha256: _digestOf(bytes ?? _apk),
        size: (bytes ?? _apk).length,
      );

  Future<Result<File>> download({String path = '/verqis.apk'}) =>
      downloadUpdateAsset(
        asset(path: path),
        into,
        onProgress: (_, _) {},
        retryPauses: const [Duration.zero, Duration.zero],
      );

  Future<bool> kept() => File('${into.path}/${asset().name}').exists();

  setUp(() async {
    requests = 0;
    served = _apk;
    announced = _apk.length;
    ranges = [];
    cutAt = _apk.length;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      requests++;
      if (request.uri.path == '/moved') {
        await request.response.redirect(
          Uri.parse('http://${server.address.host}:${server.port}/verqis.apk'),
        );
        return;
      }
      if (request.uri.path == '/large') {
        request.response.headers.contentLength = _large.length;
        for (var at = 0; at < _large.length; at += 4096) {
          request.response.add(_large.sublist(at, at + 4096));
          await request.response.flush();
        }
        await request.response.close();
        return;
      }
      if (request.uri.path == '/ranged') {
        final range = request.headers.value(HttpHeaders.rangeHeader);
        ranges.add(range);
        final from = range == null
            ? 0
            : int.parse(range.substring('bytes='.length, range.length - 1));
        final until = from < cutAt ? cutAt : _apk.length;
        if (range != null) {
          request.response
            ..statusCode = HttpStatus.partialContent
            ..headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes $from-${_apk.length - 1}/${_apk.length}',
            );
        }
        request.response.headers.contentLength = _apk.length - from;
        final socket = await request.response.detachSocket();
        socket.add(_apk.sublist(from, until));
        await socket.flush();
        socket.destroy();
        return;
      }
      request.response.headers.contentLength = announced;
      if (served.length < announced) {
        final socket = await request.response.detachSocket();
        socket.add(served);
        await socket.flush();
        socket.destroy();
        return;
      }
      request.response.add(served);
      await request.response.close();
    });
    into = await Directory.systemTemp.createTemp('verqis_update_');
  });

  tearDown(() async {
    await server.close(force: true);
    await into.delete(recursive: true);
  });

  group('downloadUpdateAsset', () {
    test('keeps the release it fetched', () async {
      final result = await download();

      expect(result, isA<Success<File>>());
      expect(await File('${into.path}/${asset().name}').readAsBytes(), _apk);
      expect(requests, 1);
    });

    test('a release a refused install left is not fetched again', () async {
      await download();
      final again = await download();

      expect(again, isA<Success<File>>());
      expect(requests, 1);
    });

    test('a file under the name with other bytes is fetched over', () async {
      await File('${into.path}/${asset().name}')
          .writeAsBytes(List<int>.filled(_apk.length, 7));

      final result = await download();

      expect(result, isA<Success<File>>());
      expect(await File('${into.path}/${asset().name}').readAsBytes(), _apk);
      expect(requests, 1);
    });

    test('an earlier release leaves the directory', () async {
      final earlier = File('${into.path}/verqis-2026.10.1+1-arm64-v8a.apk');
      await earlier.writeAsBytes(const <int>[1, 2, 3]);

      await download();

      expect(await earlier.exists(), isFalse);
      expect(into.listSync(), hasLength(1));
    });

    test('reports progress up to the whole release', () async {
      final progress = <int>[];

      await downloadUpdateAsset(
        asset(),
        into,
        onProgress: (received, total) {
          expect(total, _apk.length);
          progress.add(received);
        },
      );

      expect(progress, isNotEmpty);
      expect(progress, orderedEquals([...progress]..sort()));
      expect(progress.last, _apk.length);
    });

    test('reports a large release once per percent at most', () async {
      final progress = <int>[];

      final result = await downloadUpdateAsset(
        asset(path: '/large', bytes: _large),
        into,
        onProgress: (received, _) => progress.add(received),
      );

      expect(result, isA<Success<File>>());
      expect(progress.length, inInclusiveRange(2, 101));
      expect(progress.toSet(), hasLength(progress.length));
      expect(progress, orderedEquals([...progress]..sort()));
      expect(progress.last, _large.length);
    });

    test('other bytes of the same size are refused and dropped', () async {
      served = List<int>.filled(_apk.length, 7);

      final result = await download();

      expect(_reason(result), UpdateFailureReason.digestMismatch);
      expect(await kept(), isFalse);
    });

    test('an answer past the signed size is cut off and dropped', () async {
      served = [..._apk, ..._apk];
      announced = served.length;

      final result = await download();

      expect(_reason(result), UpdateFailureReason.digestMismatch);
      expect(await kept(), isFalse);
    });

    test('a connection lost halfway goes on from where it broke', () async {
      cutAt = 1000;

      final result = await download(path: '/ranged');

      final file = (result as Success<File>).value;
      expect(await file.readAsBytes(), _apk);
      expect(ranges, [null, 'bytes=1000-']);
    });

    test('what a lost connection left is taken by the next call', () async {
      await File('${into.path}/${asset().name}')
          .writeAsBytes(_apk.sublist(0, 3000));

      final result = await download(path: '/ranged');

      final file = (result as Success<File>).value;
      expect(await file.readAsBytes(), _apk);
      expect(ranges, ['bytes=3000-']);
    });

    test('a part of other bytes is fetched again from the start', () async {
      await File('${into.path}/${asset().name}')
          .writeAsBytes(List.filled(3000, 7));

      final result = await download(path: '/ranged');

      final file = (result as Success<File>).value;
      expect(await file.readAsBytes(), _apk);
      expect(ranges, ['bytes=3000-', null]);
    });

    test('a connection that brings nothing new is given up', () async {
      served = _apk.sublist(0, _apk.length ~/ 2);

      final result = await download();

      expect(_reason(result), UpdateFailureReason.unreachable);
      expect(requests, 3);
    });

    test('a redirect off HTTPS is refused', () async {
      final result = await download(path: '/moved');

      expect(_reason(result), UpdateFailureReason.refused);
      expect(await kept(), isFalse);
    });
  });
}
