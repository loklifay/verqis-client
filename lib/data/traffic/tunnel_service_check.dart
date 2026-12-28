import 'dart:async';
import 'dart:convert';
import 'dart:io' hide BytesBuilder;
import 'dart:isolate';
import 'dart:typed_data' show BytesBuilder;

import '../../core/logging/app_logger.dart';
import '../../domain/traffic/route_explanation.dart';
import 'service_availability.dart';

const AppLogger _logger = AppLogger('services');

/// Null for no answer. [body] is cut at [_bodyLimit].
typedef ServiceResponse = ({int status, String redirect, String body});

typedef ServiceAsker = Future<ServiceResponse?> Function(Uri url);

/// Where the live session sends a name, null where its engine cannot say.
typedef DirectionsAsker = Future<Set<RouteDirection>?> Function(String host);

const Duration _requestTimeout = Duration(seconds: 12);

/// The signs stand well before this in the pages asked.
const int _bodyLimit = 4 * 1024 * 1024;

/// The services as the exit of the live tunnel sees them, asked from the
/// device. A site any address of which goes past the tunnel is not asked: it
/// would answer about the device. Null where the engine cannot say.
Future<List<ServiceAnswer>?> checkServicesThroughTunnel({
  required DirectionsAsker directionsOf,
  ServiceAsker ask = askService,
}) async {
  final hosts = {
    for (final request in serviceRequests) Uri.parse(request.url).host,
  };
  final directions = Map.fromIterables(
    hosts,
    await Future.wait(hosts.map(directionsOf)),
  );
  if (directions.values.contains(null)) return null;
  bool inTunnel(ServiceRequest request) =>
      directions[Uri.parse(request.url).host]?.every(
        (direction) => direction == RouteDirection.tunnel,
      ) ??
      false;
  final past = {
    for (final request in serviceRequests)
      if (!inTunnel(request)) request.service,
  };

  final asked = [
    for (final request in serviceRequests)
      if (!past.contains(request.service)) request,
  ];
  final responses = await Future.wait([
    for (final request in asked) ask(Uri.parse(request.url)),
  ]);
  final probes = await Isolate.run(() => _probesOf(asked, responses));
  return [
    for (final service in CheckedService.values)
      past.contains(service)
          ? (service: service, reach: ServiceReach.pastTunnel, region: null)
          : serviceAnswerOf(service, probes),
  ];
}

Map<String, ServiceProbe> _probesOf(
  List<ServiceRequest> requests,
  List<ServiceResponse?> responses,
) => {
  for (final (index, request) in requests.indexed)
    if (responses[index] case (:final status, :final redirect, :final body))
      request.name: ServiceProbe(
        status: status,
        redirect: redirect,
        matches: [
          for (final sign in request.signs)
            for (final match in _signOf(sign).allMatches(body)) ?match.group(0),
        ],
      ),
};

/// `grep` escapes the braces a Dart expression has bare.
RegExp _signOf(String sign) =>
    RegExp(sign.replaceAll(r'\{', '{').replaceAll(r'\}', '}'), multiLine: true);

Future<ServiceResponse?> askService(Uri url) async {
  final client = HttpClient()
    ..connectionTimeout = _requestTimeout
    ..userAgent = serviceUserAgent;
  try {
    return await _ask(client, url).timeout(_requestTimeout);
  } on TimeoutException {
    return null;
  } on Exception catch (error, stackTrace) {
    _logger.warning('A service did not answer', error, stackTrace);
    return null;
  } finally {
    client.close(force: true);
  }
}

Future<ServiceResponse> _ask(HttpClient client, Uri url) async {
  final request = await client.getUrl(url)
    ..followRedirects = false;
  request.headers.set(HttpHeaders.cookieHeader, serviceCookie);
  final response = await request.close();
  final body = BytesBuilder(copy: false);
  await for (final chunk in response) {
    body.add(chunk);
    if (body.length >= _bodyLimit) break;
  }
  final location = response.headers.value(HttpHeaders.locationHeader);
  return (
    status: response.statusCode,
    redirect: location == null ? '' : '${url.resolve(location)}',
    body: utf8.decode(body.takeBytes(), allowMalformed: true),
  );
}
