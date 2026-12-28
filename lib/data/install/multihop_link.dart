import 'dart:convert';
import 'dart:io';

import '../../domain/protocol/protocol_config.dart';
import '../config/awg_overhead.dart';
import '../config/config_keys.dart';
import '../config/json_read.dart';

/// Outside `awg*`: `awg1` is the second entrance's interface.
const String hopInterface = 'hop0';

/// `Address` would clash with the entry's own clients, as both default to
/// `10.8.1.0/24`, so the source is rewritten.
const Set<String> _keysOutOfHopConfig = {
  WireGuardConfKeys.address,
  WireGuardConfKeys.dns,
  WireGuardConfKeys.mtu,
  'Table',
  ConfigKeys.specialJunk1,
  ConfigKeys.specialJunk2,
  ConfigKeys.specialJunk3,
  ConfigKeys.specialJunk4,
  ConfigKeys.specialJunk5,
};

const List<String> _signatureKeys = [
  ConfigKeys.specialJunk1,
  ConfigKeys.specialJunk2,
  ConfigKeys.specialJunk3,
  ConfigKeys.specialJunk4,
  ConfigKeys.specialJunk5,
];

/// IPv6, UDP, transport header and tag, for both families as the engines
/// reserve it.
const int wireGuardPacketReserve = 80;

final RegExp _keyLine = RegExp(r'^\s*#?\s*([A-Za-z0-9]+)\s*=');

/// `Table = off` keeps `awg-quick` off the entry's routing. The hook adds the
/// route.
String hopConfigFrom(String issued) {
  final kept = <String>[];
  var placed = false;
  for (final line in const LineSplitter().convert(issued)) {
    final key = _keyLine.firstMatch(line)?.group(1);
    if (key != null && _keysOutOfHopConfig.contains(key)) continue;
    kept.add(line);
    if (line.trim() == '[Interface]') {
      kept.add('Table = off');
      placed = true;
    }
  }
  if (!placed) kept.insert(0, '[Interface]\nTable = off');
  return '${kept.join('\n').trimRight()}\n';
}

/// Set through `awg set`: `awg-quick` cannot read values in angle brackets.
Map<String, String> hopSignaturesOf(Map<String, Object?> client) => {
  for (final key in _signatureKeys)
    if (readString(client, key) case final String value)
      if (value.trim().isNotEmpty) key.toLowerCase(): value.trim(),
};

/// One IPv4 address without prefix, for `SNAT --to-source`.
String? hopAddressOf(Map<String, Object?> client) {
  for (final entry in (readString(client, ConfigKeys.clientIp) ?? '').split(
    ',',
  )) {
    final address = InternetAddress.tryParse(entry.trim().split('/').first);
    if (address?.type == InternetAddressType.IPv4) return address?.address;
  }
  return null;
}

/// Per data packet. The handshake cost is left out.
int packetCostOf(Map<String, Object?> obfuscation) =>
    wireGuardPacketReserve + awgObfuscationOverhead(obfuscation).perPacket;

({String config, Map<String, String> signatures, String? address, int cost})
hopPartsOf(ProtocolConfig issued) => (
  config: hopConfigFrom(readString(issued.client, ConfigKeys.config) ?? ''),
  signatures: hopSignaturesOf(issued.client),
  address: hopAddressOf(issued.client),
  cost: packetCostOf(issued.client),
);
