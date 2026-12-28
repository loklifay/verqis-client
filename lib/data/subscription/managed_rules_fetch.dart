import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/logging/app_logger.dart';

const AppLogger _logger = AppLogger('subscription');

/// A set of thousands of rules stays well under it.
const int _largestSet = 512 * 1024;

const Duration _patience = Duration(seconds: 10);

/// Bounds the whole request, which a body that keeps trickling would not.
const Duration _whole = Duration(seconds: 30);

/// What a responder inside the tunnel said: [ResponderFound] a body,
/// [ResponderAbsent] that it holds nothing there, [ResponderSilent] nothing
/// usable at all.
sealed class ResponderAnswer {
  const ResponderAnswer();
}

final class ResponderFound extends ResponderAnswer {
  const ResponderFound(this.body);

  final String body;
}

final class ResponderAbsent extends ResponderAnswer {
  const ResponderAbsent();
}

final class ResponderSilent extends ResponderAnswer {
  const ResponderSilent();
}

/// The body the server answers at [uri], or null where nothing usable came
/// [within] the deadline: silence says nothing about the set, so the caller
/// keeps what it holds.
Future<String?> fetchManagedRules(Uri uri, {Duration within = _whole}) async =>
    switch (await fetchFromResponder(uri, within: within)) {
      ResponderFound(:final body) => body,
      ResponderAbsent() || ResponderSilent() => null,
    };

/// Only a 404 is [ResponderAbsent]: any other refusal says nothing about what
/// the server holds.
Future<ResponderAnswer> fetchFromResponder(
  Uri uri, {
  Duration within = _whole,
}) async {
  final client = HttpClient()
    ..connectionTimeout = _patience
    // The address lives inside the tunnel, a system proxy cannot reach it.
    ..findProxy = (_) => 'DIRECT';
  try {
    return await _read(client, uri).timeout(within);
  } on Object catch (error, stackTrace) {
    _logger.warning('The server responder was not asked', error, stackTrace);
    return const ResponderSilent();
  } finally {
    // Also what drops an error body left unread and an answer cut midway.
    client.close(force: true);
  }
}

Future<ResponderAnswer> _read(HttpClient client, Uri uri) async {
  final request = await client.getUrl(uri).timeout(_patience);
  final response = await request.close().timeout(_patience);
  if (response.statusCode == HttpStatus.notFound) {
    return const ResponderAbsent();
  }
  if (response.statusCode != HttpStatus.ok) {
    _logger.warning('The server responder answered ${response.statusCode}');
    return const ResponderSilent();
  }
  final bytes = <int>[];
  await for (final chunk in response.timeout(_patience)) {
    bytes.addAll(chunk);
    if (bytes.length > _largestSet) {
      _logger.warning('The server responder answered more than any set');
      return const ResponderSilent();
    }
  }
  return ResponderFound(utf8.decode(bytes));
}
