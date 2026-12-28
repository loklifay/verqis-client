import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../github_releases.dart';
import 'geo_tables.dart';
import '../../core/file_paths.dart';

const AppLogger _logger = AppLogger('geo');

/// `total` is zero while unknown.
typedef GeoDownloadProgress = void Function(int received, int total);

typedef DownloadedGeoTables = ({
  DownloadedGeoTable geoip,
  DownloadedGeoTable geosite,
});

typedef GeoReleaseTags = ({String geoip, String geosite});

abstract interface class GeoTablesDownloader {
  /// The tags each source calls latest, with nothing downloaded.
  Future<Result<GeoReleaseTags>> latest();

  /// [releases] pins the tags already read, else the latest are asked.
  Future<Result<DownloadedGeoTables>> download(
    Directory into, {
    required GeoDownloadProgress onProgress,
    GeoReleaseTags? releases,
  });
}

/// 23 MB `geoip.dat` plus 0.7 MB `dlc.dat.zip` as of September 2026.
const int geoDownloadEstimateBytes = 24 * 1000 * 1000;

final class GithubGeoTablesDownloader implements GeoTablesDownloader {
  GithubGeoTablesDownloader({
    Uri? origin,
    this.silence = const Duration(seconds: 30),
  }) : origin = origin ?? githubReleases;

  final Uri origin;

  /// How long the server may send nothing. No limit on the whole: 25 MB over a
  /// slow link takes minutes.
  final Duration silence;

  static const Duration _connectTimeout = Duration(seconds: 15);

  static int _ceilingOf(GeoTableSource source) => switch (source) {
    GeoTableSource.geoip => 64 * 1024 * 1024,
    GeoTableSource.geosite => 8 * 1024 * 1024,
  };

  @override
  Future<Result<GeoReleaseTags>> latest() => _guarded((client) async {
    final geoip = await _latestTag(client, GeoTableSource.geoip);
    final geosite = await _latestTag(client, GeoTableSource.geosite);
    return (geoip: geoip, geosite: geosite);
  });

  @override
  Future<Result<DownloadedGeoTables>> download(
    Directory into, {
    required GeoDownloadProgress onProgress,
    GeoReleaseTags? releases,
  }) => _guarded((client) async {
    final geoip = await _release(
      client,
      GeoTableSource.geoip,
      tag: releases?.geoip,
    );
    final geosite = await _release(
      client,
      GeoTableSource.geosite,
      tag: releases?.geosite,
    );

    final geoipAnswer = await _open(client, geoip.table, GeoTableSource.geoip);
    final geositeAnswer = await _open(
      client,
      geosite.table,
      GeoTableSource.geosite,
    );

    final total =
        geoipAnswer.contentLength < 0 || geositeAnswer.contentLength < 0
        ? 0
        : geoipAnswer.contentLength + geositeAnswer.contentLength;
    var received = 0;
    void arrived(int count) {
      received += count;
      onProgress(received, total);
    }

    final paths = await Future.wait([
      _save(geoipAnswer, into, GeoTableSource.geoip, arrived),
      _save(geositeAnswer, into, GeoTableSource.geosite, arrived),
    ]);
    return (
      geoip: (path: paths[0], release: geoip.tag, digest: geoip.digest),
      geosite: (path: paths[1], release: geosite.tag, digest: geosite.digest),
    );
  });

  Future<Result<T>> _guarded<T>(
    Future<T> Function(HttpClient client) work,
  ) async {
    final client = HttpClient()..connectionTimeout = _connectTimeout;
    try {
      return Result.success(await work(client));
    } on GeoTablesFailure catch (failure) {
      return Result.failure(failure);
    } on FileSystemException catch (error) {
      _logger.warning('A downloaded table could not be written', error);
      return const Result.failure(
        GeoTablesFailure(GeoTablesFailureReason.storageFailed),
      );
    } on Object catch (error) {
      _logger.warning('The tables did not arrive: $error');
      return const Result.failure(
        GeoTablesFailure(GeoTablesFailureReason.unreachable),
      );
    } finally {
      client.close(force: true);
    }
  }

  /// Pins the tag once, since two requests to «latest» could straddle a new
  /// release and mismatch the digest.
  Future<({String tag, Uri table, String digest})> _release(
    HttpClient client,
    GeoTableSource source, {
    String? tag,
  }) async {
    final pinned = tag ?? await _latestTag(client, source);
    Uri asset(String name) =>
        origin.resolve('${source.repository}/releases/download/$pinned/$name');
    final digest = digestOf(
      await _text(client, asset('${source.asset}.sha256sum'), source),
    );
    if (digest == null) {
      _logger.warning(
        '${source.repository} $pinned published no usable digest',
      );
      throw const GeoTablesFailure(GeoTablesFailureReason.refused);
    }
    return (tag: pinned, table: asset(source.asset), digest: digest);
  }

  Future<String> _latestTag(HttpClient client, GeoTableSource source) async {
    final response = await _answer(
      latestReleaseRequest(client, source.repository, origin: origin),
    );
    response.drain<void>().ignore();

    final tag = latestReleaseTag(response, source.repository, origin: origin);
    if (tag == null) {
      _logger.warning(
        '${source.repository} answered ${response.statusCode} for its latest '
        'release',
      );
      throw const GeoTablesFailure(GeoTablesFailureReason.refused);
    }
    return tag;
  }

  Future<String> _text(
    HttpClient client,
    Uri address,
    GeoTableSource source,
  ) async {
    final response = await _open(client, address, source);
    final bytes = <int>[];
    await for (final chunk in response.timeout(silence)) {
      bytes.addAll(chunk);
      if (bytes.length > 4096) {
        throw const GeoTablesFailure(GeoTablesFailureReason.tooLarge);
      }
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  Future<HttpClientResponse> _answer(Future<HttpClientRequest> request) =>
      request.then((opened) => opened.close()).timeout(silence);

  /// Checks the scheme of every redirect, since `HttpClient` silently follows
  /// one off HTTPS. Compared against the origin so a test can use loopback.
  Future<HttpClientResponse> _open(
    HttpClient client,
    Uri address,
    GeoTableSource source,
  ) async {
    final response = await _answer(client.getUrl(address));
    final offHttps = response.redirects.any(
      (redirect) => redirect.location.scheme != origin.scheme,
    );
    if (offHttps || response.statusCode != HttpStatus.ok) {
      response.drain<void>().ignore();
      _logger.warning(
        '${source.repository} answered ${response.statusCode}'
        '${offHttps ? ' off HTTPS' : ''}',
      );
      throw const GeoTablesFailure(GeoTablesFailureReason.refused);
    }
    if (response.contentLength > _ceilingOf(source)) {
      response.drain<void>().ignore();
      throw const GeoTablesFailure(GeoTablesFailureReason.tooLarge);
    }
    return response;
  }

  Future<String> _save(
    HttpClientResponse response,
    Directory into,
    GeoTableSource source,
    void Function(int count) arrived,
  ) async {
    final file = File(pathIn(into.path, source.asset));
    final sink = file.openWrite();
    var written = 0;
    try {
      // A chunked answer declares no length.
      await for (final chunk in response.timeout(silence)) {
        written += chunk.length;
        if (written > _ceilingOf(source)) {
          throw const GeoTablesFailure(GeoTablesFailureReason.tooLarge);
        }
        sink.add(chunk);
        arrived(chunk.length);
      }
    } finally {
      await sink.close();
    }
    return file.path;
  }
}

/// Lower case, or null when the file does not open with a digest.
String? digestOf(String sha256sum) {
  final match = RegExp(r'^\s*([0-9a-fA-F]{64})(?:\s|$)').firstMatch(sha256sum);
  return match?.group(1)?.toLowerCase();
}
