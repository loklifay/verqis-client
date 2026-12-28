import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/dart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/geo/geo_download.dart';

/// Releases as GitHub serves them: `releases/latest` redirects to a tag.
final class FakeReleases {
  FakeReleases({this.tag = '202609050329'});

  final String tag;
  late final HttpServer _server;

  /// What each file answers with, by name. A name that is not here is a 503.
  final Map<String, List<int>> files = <String, List<int>>{};

  final List<String> asked = <String>[];

  /// Ends every answer after its first byte, or before it where [silent].
  bool stalls = false;
  bool silent = false;

  /// Set to answer `releases/latest` with something that is not a redirect to
  /// a tag of this repository.
  String? latestLeadsTo;

  Uri get origin =>
      Uri.parse('http://${_server.address.host}:${_server.port}/');

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((request) async {
      final path = request.uri.path;
      asked.add(path);
      if (silent) return;
      if (path.endsWith('/releases/latest')) {
        final repository = path.substring(
          1,
          path.length - '/releases/latest'.length,
        );
        request.response.statusCode = HttpStatus.found;
        request.response.headers.set(
          HttpHeaders.locationHeader,
          latestLeadsTo ?? '/$repository/releases/tag/$tag',
        );
        await _end(request.response);
        return;
      }
      final name = path.split('/').last;
      final body = files[name];
      if (body == null) {
        request.response.statusCode = HttpStatus.serviceUnavailable;
        await _end(request.response);
        return;
      }
      request.response.headers.contentLength = body.length;
      request.response.add(body);
      await request.response.close();
    });
  }

  Future<void> _end(HttpResponse response) async {
    if (!stalls) return response.close();
    response
      ..contentLength = 100
      ..write('a');
    await response.flush();
  }

  Future<void> stop() => _server.close(force: true);

  /// Puts [bytes] under [name] with the digest file beside it.
  void publish(String name, List<int> bytes, {String? digest}) {
    files[name] = bytes;
    files['$name.sha256sum'] = utf8.encode(
      '${digest ?? digestOf(bytes)}  $name\n',
    );
  }
}

String digestOf(List<int> bytes) => const DartSha256()
    .hashSync(bytes)
    .bytes
    .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
    .join();

void main() {
  late FakeReleases releases;
  late Directory into;
  late GithubGeoTablesDownloader downloader;

  final geoip = Uint8List.fromList(List<int>.generate(4096, (index) => index));
  final geosite = Uint8List.fromList(utf8.encode('a category table'));

  setUp(() async {
    releases = FakeReleases();
    await releases.start();
    releases.publish('geoip.dat', geoip);
    releases.publish('dlc.dat.zip', geosite);
    into = Directory.systemTemp.createTempSync('geo-download');
    downloader = GithubGeoTablesDownloader(origin: releases.origin);
  });

  tearDown(() async {
    await releases.stop();
    into.deleteSync(recursive: true);
  });

  Future<Result<DownloadedGeoTables>> download({
    void Function(int received, int total)? onProgress,
  }) => downloader.download(into, onProgress: onProgress ?? (_, _) {});

  test(
    'both tables arrive with the release and the digest beside them',
    () async {
      var last = (received: 0, total: 0);

      final downloaded = await download(
        onProgress: (received, total) =>
            last = (received: received, total: total),
      );

      final tables = (downloaded as Success<DownloadedGeoTables>).value;
      expect(File(tables.geoip.path).readAsBytesSync(), geoip);
      expect(File(tables.geosite.path).readAsBytesSync(), geosite);
      expect(tables.geoip.release, releases.tag);
      expect(tables.geoip.digest, digestOf(geoip));
      expect(tables.geosite.digest, digestOf(geosite));
      expect(last.received, geoip.length + geosite.length);
      expect(last.total, geoip.length + geosite.length);
    },
  );

  test('a digest file that is not one is refused', () async {
    releases.files['geoip.dat.sha256sum'] = utf8.encode('404: Not Found');

    final downloaded = await download();

    expect(
      (downloaded as Failure<DownloadedGeoTables>).failure,
      const GeoTablesFailure(GeoTablesFailureReason.refused),
    );
  });

  test('a missing file is refused rather than saved empty', () async {
    releases.files.remove('dlc.dat.zip');

    final downloaded = await download();

    expect(
      (downloaded as Failure<DownloadedGeoTables>).failure,
      const GeoTablesFailure(GeoTablesFailureReason.refused),
    );
  });

  test('a «latest» that leads elsewhere is refused', () async {
    releases.latestLeadsTo = '/someone/else/releases/tag/1';

    final downloaded = await download();

    expect(
      (downloaded as Failure<DownloadedGeoTables>).failure,
      const GeoTablesFailure(GeoTablesFailureReason.refused),
    );
  });

  test('nothing answering at all is one failure, not an exception', () async {
    await releases.stop();

    final downloaded = await download();

    expect(
      (downloaded as Failure<DownloadedGeoTables>).failure,
      const GeoTablesFailure(GeoTablesFailureReason.unreachable),
    );
  });

  test('the latest tags are read with no table downloaded', () async {
    final latest = await downloader.latest();

    expect((latest as Success<GeoReleaseTags>).value, (
      geoip: releases.tag,
      geosite: releases.tag,
    ));
    expect(releases.asked.every((path) => path.endsWith('/latest')), isTrue);
  });

  test('pinned tags are downloaded without asking for the latest', () async {
    final downloaded = await downloader.download(
      into,
      onProgress: (_, _) {},
      releases: (geoip: '202612010000', geosite: '20261211000000'),
    );

    final tables = (downloaded as Success<DownloadedGeoTables>).value;
    expect(tables.geoip.release, '202612010000');
    expect(tables.geosite.release, '20261211000000');
    expect(releases.asked, isNot(contains(endsWith('/releases/latest'))));
    expect(
      releases.asked,
      contains('/v2fly/geoip/releases/download/202612010000/geoip.dat'),
    );
  });

  group('a server that goes quiet', () {
    setUp(
      () => downloader = GithubGeoTablesDownloader(
        origin: releases.origin,
        silence: const Duration(milliseconds: 200),
      ),
    );

    test('before its answer is a failure', () async {
      releases.silent = true;

      expect(
        (await downloader.latest() as Failure<GeoReleaseTags>).failure,
        const GeoTablesFailure(GeoTablesFailureReason.unreachable),
      );
    });

    test('in the body of a redirect has named the release already', () async {
      releases.stalls = true;

      expect(
        (await downloader.latest() as Success<GeoReleaseTags>).value.geoip,
        releases.tag,
      );
    });

    test('in the body of a refusal is still a refusal', () async {
      releases
        ..stalls = true
        ..files.clear();

      expect(
        (await download() as Failure<DownloadedGeoTables>).failure,
        const GeoTablesFailure(GeoTablesFailureReason.refused),
      );
    });
  });
}
