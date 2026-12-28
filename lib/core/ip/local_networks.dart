import 'dart:io';

import 'subnet.dart';

/// One list for every platform, so the switch means the same on Android and
/// the desktop. Not `geoip:private`, which also carries `0.0.0.0/8`,
/// `127.0.0.0/8` and `240.0.0.0/4`.
const List<String> localNetworkPrefixes = <String>[
  '10.0.0.0/8',
  '172.16.0.0/12',
  '192.168.0.0/16',

  '169.254.0.0/16',

  // mDNS lives in the local network control block.
  '224.0.0.0/24',

  // Administratively scoped (RFC 2365): SSDP, WS-Discovery, casting groups.
  '239.0.0.0/8',

  '255.255.255.255/32',

  'fe80::/10',
  'fc00::/7',
  'ff02::/16',

  // No CGNAT `100.64.0.0/10`: a phone whose uplink sits in it would bypass the tunnel.
];

/// The part of [localNetworkPrefixes] a network's own subnets may narrow:
/// link-local, multicast and broadcast belong to every network at once.
const List<String> connectedOnlyPrefixes = <String>[
  '10.0.0.0/8',
  '172.16.0.0/12',
  '192.168.0.0/16',
  'fc00::/7',
];

bool isLocalAddress(InternetAddress address) =>
    address.isLoopback ||
    localNetworkPrefixes.any((prefix) => cidrContains(prefix, address.address));

/// A literal address on the LAN itself, a name is not looked up.
bool isLanHost(String host) {
  final address = InternetAddress.tryParse(host);
  return address != null && !address.isLoopback && isLocalAddress(address);
}
