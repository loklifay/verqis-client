import '../../core/logging/app_logger.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../storage/digest_file_store.dart';

/// One table of a provider's set, as the engines name it.
typedef ProviderGeoTableKey = ({RuleKind kind, String digest});

final RegExp _fileName = RegExp(r'^(geoip|geosite)-([0-9a-f]{64})\.dat$');

/// A sibling of the device's `geo`, reached by the cores as `../geo-provider/...`
/// from their asset directory. A contract with `GeoTables.kt` on Android and
/// with the service's copy on the desktop.
final class ProviderGeoTablesStore
    extends DigestFileStore<ProviderGeoTableKey> {
  ProviderGeoTablesStore(super.root)
    : super(
        directoryName: directoryName,
        nameOf: _nameOf,
        keyOf: _keyOf,
        digestOf: _digestOf,
        logger: const AppLogger('geo'),
        one: 'A provider table',
        all: 'The provider tables',
      );

  static const String directoryName = 'geo-provider';

  static String fileName(RuleKind kind, String digest) =>
      '${kind.name}-$digest.dat';

  /// As the XRay core reads it, from its asset directory.
  static String coreName(RuleKind kind, String digest) =>
      '../$directoryName/${fileName(kind, digest)}';

  static String _nameOf(ProviderGeoTableKey key) =>
      fileName(key.kind, key.digest);

  static String _digestOf(ProviderGeoTableKey key) => key.digest;

  static ProviderGeoTableKey? _keyOf(String name) {
    final match = _fileName.firstMatch(name);
    if (match == null) return null;
    final kind = match.group(1) == 'geoip' ? RuleKind.geoip : RuleKind.geosite;
    return (kind: kind, digest: match.group(2) ?? '');
  }
}
