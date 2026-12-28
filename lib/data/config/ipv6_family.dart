import 'dart:io';

import '../../domain/connection/ipv6_mode.dart';
import '../../domain/protocol/protocol_config.dart';
import 'config_keys.dart';
import 'json_read.dart';

const String _ipv6Default = '::/0';

/// A route for a family the interface has no address of carries nothing.
bool carriesIpv6Address(String? clientIp) => _entriesOf(clientIp).any(_isIpv6);

/// Only a config that claims everything is reshaped, an explicit split is left
/// as its author made it. «Block» keeps `::/0` without the address. An access
/// with no IPv4 address stays in the tunnel: no other family is left to carry.
Map<String, Object?> withIpv6Mode(Map<String, Object?> client, Ipv6Mode mode) {
  final allowed = readStringList(client, ConfigKeys.allowedIps);
  if (!allowed.any(_isIpv4Default)) return client;

  final address = readString(client, ConfigKeys.clientIp);
  final effective = _carriesOnlyIpv6(address)
      ? Ipv6Mode.tunnel
      : mode.effectiveFor(addressIssued: carriesIpv6Address(address));

  return <String, Object?>{
    ...client,
    ConfigKeys.allowedIps: <String>[
      for (final entry in allowed)
        if (!_isIpv6(entry)) entry,
      if (effective != Ipv6Mode.bypass) _ipv6Default,
    ],
    if (effective != Ipv6Mode.tunnel && address != null)
      ConfigKeys.clientIp: _withoutIpv6(address),
  };
}

/// What a WireGuard-family client half does with the family, read off its
/// routes and address. Null where it names no routes.
Ipv6Mode? ipv6ModeOfRoutes(Map<String, Object?> client) {
  final allowed = readStringList(client, ConfigKeys.allowedIps);
  if (allowed.isEmpty) return null;
  if (!allowed.any(_isIpv6Default)) return Ipv6Mode.bypass;
  return carriesIpv6Address(readString(client, ConfigKeys.clientIp))
      ? Ipv6Mode.tunnel
      : Ipv6Mode.block;
}

/// A split of its own, which [withIpv6Mode] leaves as its author made it.
bool namesOwnRoutes(Map<String, Object?> client) {
  final allowed = readStringList(client, ConfigKeys.allowedIps);
  return allowed.isNotEmpty && !allowed.any(_isIpv4Default);
}

/// XRay is issued no address of the family, so the exit may have none: the
/// interface refuses the family rather than let the core accept and drop it.
Ipv6Mode xrayIpv6Mode(Ipv6Mode mode) => mode.effectiveFor(addressIssued: false);

/// Must agree with `bypassesIPv6` and the XRay session in the desktop service,
/// otherwise the screen describes a session other than the one running.
bool leavesIpv6OutsideTheTunnel(ProtocolConfig config, Ipv6Mode mode) {
  if (config is XrayProtocolConfig) {
    return xrayIpv6Mode(mode) == Ipv6Mode.bypass;
  }
  final allowed = readStringList(
    withIpv6Mode(config.client, mode),
    ConfigKeys.allowedIps,
  );
  return allowed.any(_isIpv4Default) && !allowed.any(_isIpv6Default);
}

/// Whether the reshaped config routes IPv6 into the tunnel with an address of
/// its own: [Ipv6Mode.tunnel], not [Ipv6Mode.block], which keeps `::/0` but
/// drops the address. The Android classifier needs a rule toward the tunnel.
bool carriesIpv6InsideTheTunnel(Map<String, Object?> client, Ipv6Mode mode) {
  final reshaped = withIpv6Mode(client, mode);
  final allowed = readStringList(reshaped, ConfigKeys.allowedIps);
  return allowed.any(_isIpv6Default) &&
      carriesIpv6Address(readString(reshaped, ConfigKeys.clientIp));
}

List<String> _entriesOf(String? line) => [
  for (final entry in (line ?? '').split(','))
    if (entry.trim().isNotEmpty) entry.trim(),
];

InternetAddress? _addressOf(String entry) =>
    InternetAddress.tryParse(entry.split('/').first.trim());

bool _isIpv6(String entry) =>
    _addressOf(entry)?.type == InternetAddressType.IPv6;

bool _isIpv4Default(String entry) =>
    _isDefaultOf(entry, InternetAddressType.IPv4);

bool _isIpv6Default(String entry) =>
    _isDefaultOf(entry, InternetAddressType.IPv6);

bool _isDefaultOf(String entry, InternetAddressType family) {
  final parts = entry.split('/');
  return parts.length == 2 &&
      int.tryParse(parts[1].trim()) == 0 &&
      _addressOf(entry)?.type == family;
}

bool _carriesOnlyIpv6(String? line) {
  final entries = _entriesOf(line);
  return entries.isNotEmpty && entries.every(_isIpv6);
}

String _withoutIpv6(String line) => [
  for (final entry in _entriesOf(line))
    if (!_isIpv6(entry)) entry,
].join(', ');
