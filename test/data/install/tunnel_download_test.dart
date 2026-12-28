import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/install/tunnel_download.dart';

void main() {
  const downloader = HttpTunnelDownloader();
  const limit = Duration(seconds: 5);
  late HttpServer server;
  late Future<void> Function(HttpResponse response) answer;

  Uri url() => Uri.http('${server.address.host}:${server.port}', '/');

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) => answer(request.response));
  });

  tearDown(() => server.close(force: true));

  test('counts the bytes that came', () async {
    answer = (response) async {
      response.add(Uint8List(1 << 20));
      await response.close();
    };

    final sample = await downloader.pull(url(), limit: limit);

    expect(sample?.bytes, 1 << 20);
    expect(sample?.megabitsPerSecond, greaterThan(0));
  });

  test('too little to tell the speed by is no answer', () async {
    answer = (response) async {
      response.add(Uint8List(1024));
      await response.close();
    };

    expect(await downloader.pull(url(), limit: limit), isNull);
  });

  test('a refusal is no answer', () async {
    answer = (response) async {
      response.statusCode = HttpStatus.serviceUnavailable;
      await response.close();
    };

    expect(await downloader.pull(url(), limit: limit), isNull);
  });

  test('a server that is not there is no answer', () async {
    final gone = url();
    await server.close(force: true);

    expect(await downloader.pull(gone, limit: limit), isNull);
  });

  test('the rate is in megabits', () {
    expect(
      (bytes: 1000000, elapsed: const Duration(seconds: 2)).megabitsPerSecond,
      4,
    );
    expect((bytes: 1000000, elapsed: Duration.zero).megabitsPerSecond, 0);
  });
}
