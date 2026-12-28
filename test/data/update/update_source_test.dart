import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/update/update_source.dart';
import 'package:verqis_client/domain/update/release_version.dart';
import 'package:verqis_client/domain/update/update_release.dart';

const String _repository = 'owner/verqis-client';
const String _tag = 'v2026.9.28';

Map<String, Object?> _signed() =>
    jsonDecode(File('test/data/update/signed_release.json').readAsStringSync())
        as Map<String, Object?>;

/// GitHub's releases as the source reads them: `latest` redirects to the tag,
/// and the assets sit under `download/<tag>`.
final class FakeReleases {
  late final HttpServer _server;

  int latestStatus = HttpStatus.found;
  String? location;
  String? manifest;
  String? signature;

  /// Answers whose body starts and never ends: the latest redirect, or a
  /// refusal of the manifest.
  bool stallRedirect = false;
  bool stallRefusal = false;

  Uri get origin => Uri.parse('http://127.0.0.1:${_server.port}/');

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen(_answer);
    location = '/$_repository/releases/tag/${Uri.encodeComponent(_tag)}';
  }

  Future<void> stop() => _server.close(force: true);

  void _answer(HttpRequest request) {
    final response = request.response;
    final path = Uri.decodeComponent(request.uri.path);
    if (path == '/$_repository/releases/latest') {
      response.statusCode = latestStatus;
      if (location case final String target) {
        response.headers.set(HttpHeaders.locationHeader, target);
      }
      if (stallRedirect) {
        _stall(response);
        return;
      }
    } else if (stallRefusal && path.endsWith('/$_tag/verqis-update.json')) {
      response.statusCode = HttpStatus.serviceUnavailable;
      _stall(response);
      return;
    } else if (path.endsWith('/$_tag/verqis-update.json') && manifest != null) {
      response.write(manifest);
    } else if (path.endsWith('/$_tag/verqis-update.json.sig') &&
        signature != null) {
      response.write(signature);
    } else {
      response.statusCode = HttpStatus.notFound;
    }
    response.close();
  }

  void _stall(HttpResponse response) {
    response
      ..contentLength = 1024
      ..write('x');
    unawaited(response.flush());
  }
}

UpdateFailureReason _reason(Result<UpdateRelease?> result) => switch (result) {
  Failure(failure: UpdateFailure(:final reason)) => reason,
  _ => fail('expected an update failure, got $result'),
};

void main() {
  late FakeReleases releases;
  late GithubUpdateSource source;

  setUp(() async {
    releases = FakeReleases();
    await releases.start();
    final signed = _signed();
    releases
      ..manifest = signed['manifest']! as String
      ..signature = signed['signature']! as String;
    source = GithubUpdateSource(
      repository: _repository,
      publicKeys: [base64.decode(signed['publicKey']! as String)],
      origin: releases.origin,
    );
  });

  tearDown(() => releases.stop());

  group('the latest release', () {
    test('is read from the tag the redirect names', () async {
      final result = await source.latest();

      expect(switch (result) {
        Success(value: final release?) => release.version,
        _ => fail('expected a release, got $result'),
      }, const ReleaseVersion(2026, 9, 28, 1));
    });

    test('is none yet in a repository without releases', () async {
      releases
        ..latestStatus = HttpStatus.notFound
        ..location = null;

      final result = await source.latest();

      expect(result, isA<Success<UpdateRelease?>>());
      expect((result as Success<UpdateRelease?>).value, isNull);
    });

    test('is refused when the redirect leads anywhere but a tag', () async {
      releases.location = '/$_repository/pulls';

      expect(_reason(await source.latest()), UpdateFailureReason.refused);
    });

    test('is refused when the manifest is not there', () async {
      releases.manifest = null;

      expect(_reason(await source.latest()), UpdateFailureReason.refused);
    });

    test('is read past a redirect whose body never ends', () async {
      releases.stallRedirect = true;

      final result = await source.latest();

      expect(result, isA<Success<UpdateRelease?>>());
    });

    test('is refused when a refusal of the manifest never ends', () async {
      releases.stallRefusal = true;

      expect(_reason(await source.latest()), UpdateFailureReason.refused);
    });

    test('is refused when the manifest will not end', () async {
      releases.manifest = 'x' * (64 * 1024 + 1);

      expect(_reason(await source.latest()), UpdateFailureReason.refused);
    });

    test('is unsigned when another key signed it', () async {
      final other = GithubUpdateSource(
        repository: _repository,
        publicKeys: [List<int>.filled(32, 1)],
        origin: releases.origin,
      );

      expect(_reason(await other.latest()), UpdateFailureReason.unsigned);
    });

    test('is out of reach when nothing answers', () async {
      await releases.stop();

      expect(_reason(await source.latest()), UpdateFailureReason.unreachable);
    });
  });
}
