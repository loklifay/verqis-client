import 'dart:io';
import 'dart:typed_data';

import '../../core/ip/subnet.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/traffic/traffic_rule.dart';
import 'config_keys.dart';
import 'json_read.dart';

enum TunnelSubnetOrigin { declared, server, guessed }

typedef TunnelSubnet = ({String network, TunnelSubnetOrigin origin});

/// Keeps the local-network bypass, which sends `10.0.0.0/8` past the tunnel,
/// from stranding the tunnel's own subnet, as the classifier picks the longest
/// prefix. Without the server's subnet, a /24 and a /64 are guessed.
List<String> tunnelSubnetsOf(
  ProtocolConfig config, {
  List<String> declared = const [],
}) => [
  for (final subnet in tunnelSubnetSources(config, declared: declared))
    subnet.network,
];

/// A family [declared] names is taken from it alone, the server's subnet
/// included: whoever typed it knows the network better than the guess.
List<TunnelSubnet> tunnelSubnetSources(
  ProtocolConfig config, {
  List<String> declared = const [],
}) {
  final subnets = <TunnelSubnet>[];
  void add(String? network, TunnelSubnetOrigin origin) {
    if (network == null) return;
    if (subnets.any((subnet) => subnet.network == network)) return;
    subnets.add((network: network, origin: origin));
  }

  final declaredFamilies = <InternetAddressType>{};
  for (final entry in declared) {
    final parts = entry.split('/');
    final address = InternetAddress.tryParse(parts.first.trim());
    final width = parts.length == 2 ? int.tryParse(parts[1].trim()) : null;
    if (address == null || width == null) continue;
    declaredFamilies.add(address.type);
    add(_network(address.address, width), TunnelSubnetOrigin.declared);
  }

  final base = readString(config.server, ConfigKeys.subnetAddress);
  final cidr = int.tryParse(
    readString(config.server, ConfigKeys.subnetCidr) ?? '',
  );
  if (base != null &&
      cidr != null &&
      cidr > 0 &&
      cidr < 32 &&
      !declaredFamilies.contains(InternetAddressType.IPv4)) {
    add(_network(base, cidr), TunnelSubnetOrigin.server);
  }

  for (final address in _tunnelClientAddresses(config)) {
    final type = InternetAddress.tryParse(address.split('/').first)?.type;
    if (type == null || declaredFamilies.contains(type)) continue;
    final width = type == InternetAddressType.IPv6 ? 64 : 24;
    final network = _network(address, width);
    if (network == null ||
        subnets.any((held) => _covers(held.network, network))) {
      continue;
    }
    add(network, TunnelSubnetOrigin.guessed);
  }
  return subnets;
}

sealed class TunnelSubnetsInput {
  const TunnelSubnetsInput();
}

final class TunnelSubnetsParsed extends TunnelSubnetsInput {
  const TunnelSubnetsParsed(this.value);
  final List<String> value;
}

final class TunnelSubnetNotParsed extends TunnelSubnetsInput {
  const TunnelSubnetNotParsed(this.entry);
  final String entry;
}

/// A declared family has to hold the device's own address of that family,
/// or the declaration is a typo that would strand the tunnel itself.
final class TunnelAddressOutside extends TunnelSubnetsInput {
  const TunnelAddressOutside(this.address);
  final String address;
}

/// Separated by commas or whitespace. Empty means nothing declared.
TunnelSubnetsInput parseTunnelSubnets(String text, ProtocolConfig config) {
  final subnets = <String>[];
  for (final entry in text.split(RegExp(r'[\s,]+'))) {
    if (entry.isEmpty) continue;
    final cidr = normalizeCidr(entry);
    if (cidr == null) return TunnelSubnetNotParsed(entry);
    if (!subnets.contains(cidr)) subnets.add(cidr);
  }
  for (final address in _tunnelClientAddresses(config)) {
    final family = InternetAddress.tryParse(address)?.type;
    final declared = subnets.where(
      (cidr) => InternetAddress.tryParse(cidr.split('/').first)?.type == family,
    );
    if (declared.isNotEmpty &&
        !declared.any((cidr) => cidrContains(cidr, address))) {
      return TunnelAddressOutside(address);
    }
  }
  return TunnelSubnetsParsed(subnets);
}

/// Without the prefix each address carries.
List<String> _tunnelClientAddresses(ProtocolConfig config) {
  final address = readString(config.client, ConfigKeys.clientIp);
  if (address == null) return const [];
  return [
    for (final entry in address.split(','))
      if (entry.split('/').first.trim() case final String host
          when host.isNotEmpty)
        host,
  ];
}

bool _covers(String outer, String inner) {
  final [_, outerWidth] = outer.split('/');
  final [innerAddress, innerWidth] = inner.split('/');
  return int.parse(outerWidth) <= int.parse(innerWidth) &&
      cidrContains(outer, innerAddress);
}

String? _network(String address, int width) {
  final parsed = InternetAddress.tryParse(address.split('/').first.trim());
  if (parsed == null) return null;

  final bytes = Uint8List.fromList(parsed.rawAddress);
  if (width < 0 || width > bytes.length * 8) return null;
  final whole = width ~/ 8;
  final remainder = width % 8;
  if (remainder != 0) bytes[whole] &= (0xFF << (8 - remainder)) & 0xFF;
  for (
    var index = whole + (remainder == 0 ? 0 : 1);
    index < bytes.length;
    index++
  ) {
    bytes[index] = 0;
  }
  return '${InternetAddress.fromRawAddress(bytes).address}/$width';
}

/// Where the server answers inside the tunnel: the address the install gave its
/// interface (`subnet_address`, the network address by default). For a subnet
/// without one, its network address in IPv4 and `::1` in IPv6.
List<String> serverTunnelAddresses(
  ProtocolConfig config, {
  List<String> declared = const [],
}) {
  final own = _tunnelClientAddresses(config);
  final installed = readString(config.server, ConfigKeys.subnetAddress);
  return [
    for (final subnet in tunnelSubnetSources(config, declared: declared))
      if (_serverAddressIn(subnet, installed) case final String address
          when !own.contains(address))
        address,
  ];
}

String? _serverAddressIn(TunnelSubnet subnet, String? installed) {
  if (subnet.origin == TunnelSubnetOrigin.server) return installed;
  final [address, width] = subnet.network.split('/');
  final parsed = InternetAddress.tryParse(address);
  if (parsed == null) return null;
  final bytes = Uint8List.fromList(parsed.rawAddress);
  if (int.parse(width) >= bytes.length * 8 - 1) return null;
  if (parsed.type == InternetAddressType.IPv4) return parsed.address;
  bytes[bytes.length - 1] |= 1;
  return InternetAddress.fromRawAddress(bytes).address;
}
