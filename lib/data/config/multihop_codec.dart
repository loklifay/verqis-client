import '../../domain/server/multihop.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_patch.dart';
import 'json_read.dart';

abstract final class MultihopKeys {
  static const String exitServerId = 'exitServerId';
  static const String exitContainer = 'exitContainer';
  static const String exitClientId = 'exitClientId';
  static const String address = 'linkAddress';
  static const String config = 'link';

  /// `I1`–`I5` live beside the config: `awg-quick` refuses angle brackets.
  static const String signatures = 'signatures';
  static const String packetCost = 'cost';
  static const String addresses = 'addresses';
  static const String stayCountries = 'stayCountries';
  static const String staySubnets = 'staySubnets';
  static const String stayRanges = 'stayRanges';
}

/// XRay keeps the exit on the container, the WireGuard family in the patch
/// settings.
MultihopExit? chainExitOf(ContainerConfig container) =>
    container.multihopExit ??
    decodeMultihop(container.settingsOfPatch(ServerPatchId.multihop))?.exit;

/// Null unless the container is a chain entry. A partially readable chain is no
/// chain, otherwise the patch would look applied against an unnamed exit.
MultihopLink? decodeMultihop(Map<String, Object?> settings) {
  final exitServerId = readString(settings, MultihopKeys.exitServerId);
  final exitContainer = readString(settings, MultihopKeys.exitContainer);
  final exitClientId = readString(settings, MultihopKeys.exitClientId);
  final address = readString(settings, MultihopKeys.address);
  final config = readString(settings, MultihopKeys.config);
  if (exitServerId == null ||
      exitContainer == null ||
      exitClientId == null ||
      address == null ||
      config == null ||
      config.isEmpty) {
    return null;
  }

  return MultihopLink(
    exitServerId: exitServerId,
    exitContainer: exitContainer,
    exitClientId: exitClientId,
    address: address,
    config: config,
    signatures: {
      for (final entry in readObject(settings, MultihopKeys.signatures).entries)
        if (entry.value case final String value) entry.key: value,
    },
    packetCost: readInt(settings, MultihopKeys.packetCost) ?? 0,
    addresses: readStringList(settings, MultihopKeys.addresses),
    stay: decodeChainStay(settings),
  );
}

Map<String, Object?> encodeMultihop(MultihopLink link) => {
  MultihopKeys.exitServerId: link.exitServerId,
  MultihopKeys.exitContainer: link.exitContainer,
  MultihopKeys.exitClientId: link.exitClientId,
  MultihopKeys.address: link.address,
  MultihopKeys.config: link.config,
  if (link.signatures.isNotEmpty) MultihopKeys.signatures: link.signatures,
  MultihopKeys.packetCost: link.packetCost,
  MultihopKeys.addresses: link.addresses,
  ...encodeChainStay(link.stay),
};

ChainStay decodeChainStay(Map<String, Object?> json) => ChainStay(
  countries: readStringList(json, MultihopKeys.stayCountries),
  subnets: readStringList(json, MultihopKeys.staySubnets),
  packedRanges: readString(json, MultihopKeys.stayRanges) ?? '',
);

Map<String, Object?> encodeChainStay(ChainStay stay) => {
  if (!stay.isEmpty) ...{
    MultihopKeys.stayCountries: stay.countries,
    MultihopKeys.staySubnets: stay.subnets,
    MultihopKeys.stayRanges: stay.packedRanges,
  },
};
