import 'dart:io';

/// Overridable so a test can serve releases itself.
final Uri githubReleases = Uri.https('github.com', '/');

Uri _latestOf(Uri origin, String repository) =>
    origin.resolve('$repository/releases/latest');

/// Not closed yet, so the caller sets its own time limit. The redirect is the
/// answer and is not followed.
Future<HttpClientRequest> latestReleaseRequest(
  HttpClient client,
  String repository, {
  required Uri origin,
}) async => await client.getUrl(_latestOf(origin, repository))
  ..followRedirects = false;

/// The tag [response] to [latestReleaseRequest] redirects to, null for any
/// other answer.
String? latestReleaseTag(
  HttpClientResponse response,
  String repository, {
  required Uri origin,
}) {
  final location = response.headers.value(HttpHeaders.locationHeader);
  if (!response.isRedirect || location == null) return null;
  return releaseTagOf(
    _latestOf(origin, repository).resolve(location),
    repository,
    origin: origin,
  );
}

/// Null when [location] is not a release redirect of [repository].
String? releaseTagOf(Uri location, String repository, {Uri? origin}) {
  final from = origin ?? githubReleases;
  final prefix = '${from.path}$repository/releases/tag/';
  if (location.scheme != from.scheme || location.host != from.host) return null;
  if (!location.path.startsWith(prefix)) return null;
  final tag = Uri.decodeComponent(location.path.substring(prefix.length));
  return RegExp(r'^[0-9A-Za-z][0-9A-Za-z.+_-]*$').hasMatch(tag) ? tag : null;
}
