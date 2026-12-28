import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../domain/update/update_release.dart';
import '../github_releases.dart';
import 'update_key.dart';
import 'update_manifest.dart';

const AppLogger _logger = AppLogger('update');

/// Wired at the composition root, so tests never reach the network.
abstract interface class UpdateSource {
  Future<Result<UpdateRelease?>> latest();
}

final class GithubUpdateSource implements UpdateSource {
  GithubUpdateSource({
    required this.repository,
    required this.publicKeys,
    Uri? origin,
  }) : origin = origin ?? githubReleases;

  final String repository;
  final List<List<int>> publicKeys;
  final Uri origin;

  static const Duration _timeout = Duration(seconds: 20);

  static const int _ceiling = 64 * 1024;

  @override
  Future<Result<UpdateRelease?>> latest() async {
    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      final request = await latestReleaseRequest(
        client,
        repository,
        origin: origin,
      );
      final response = await request.close().timeout(_timeout);
      // Only the headers count, and a body that never ends must not hold the check.
      response.drain<void>().ignore();
      if (response.statusCode == HttpStatus.notFound) {
        return const Result.success(null);
      }
      final tag = latestReleaseTag(response, repository, origin: origin);
      if (tag == null) {
        _logger.warning('The latest release answered ${response.statusCode}');
        return const Result.failure(UpdateFailure(UpdateFailureReason.refused));
      }

      Uri asset(String name) =>
          origin.resolve('$repository/releases/download/$tag/$name');
      final manifest = await _text(client, asset(updateManifestName));
      final signature = await _text(client, asset(updateSignatureName));
      final release = await verifiedRelease(
        manifest: manifest,
        signature: signature,
        publicKeys: publicKeys,
      );
      if (release == null) {
        _logger.warning(
          'The manifest of $tag is not signed by the release key',
        );
        return const Result.failure(
          UpdateFailure(UpdateFailureReason.unsigned),
        );
      }
      return Result.success(release);
    } on UpdateFailure catch (failure) {
      return Result.failure(failure);
    } on Object catch (error) {
      _logger.warning('The latest release did not arrive: $error');
      return const Result.failure(
        UpdateFailure(UpdateFailureReason.unreachable),
      );
    } finally {
      client.close(force: true);
    }
  }

  /// Checks every redirect: `HttpClient` silently follows one off HTTPS.
  Future<String> _text(HttpClient client, Uri address) async {
    final response = await (await client.getUrl(address))
        .close()
        .timeout(_timeout);
    final offHttps = response.redirects.any(
      (redirect) => redirect.location.scheme != origin.scheme,
    );
    if (offHttps || response.statusCode != HttpStatus.ok) {
      response.drain<void>().ignore();
      throw const UpdateFailure(UpdateFailureReason.refused);
    }
    final bytes = <int>[];
    await for (final chunk in response.timeout(_timeout)) {
      bytes.addAll(chunk);
      if (bytes.length > _ceiling) {
        throw const UpdateFailure(UpdateFailureReason.refused);
      }
    }
    return utf8.decode(bytes);
  }
}
