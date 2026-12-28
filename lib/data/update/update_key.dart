/// Base64 Ed25519, the signing key then the spare that takes over if its
/// private half is lost. Must equal `PublicKeys` in the service's
/// `internal/update/key.go`, which a test there checks.
const List<String> updatePublicKeys = [
  '0LiB8V7y0mSbQtCbC9S83JA3GZK6tP02Ssglh5sCO38=',
  '36tULyGaCfm3IonaKBKobWmNDg8mxUD3TekAG+zX45E=',
];

/// `owner/name`. Without it a build says nothing about updates.
const String updateRepository = String.fromEnvironment('VERQIS_UPDATE_REPO');

final Uri latestReleasePage = Uri.https(
  'github.com',
  '/$updateRepository/releases/latest',
);

const String updateManifestName = 'verqis-update.json';
const String updateSignatureName = '$updateManifestName.sig';
