import 'dart:convert';

import 'package:meta/meta.dart';

import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/traffic/checked_service.dart';
import '../config/json_read.dart';
import 'container_paths.dart';

/// [route] is what the exit is laid from: every write of XRay's `server.json`
/// reads it, and without it the write takes the exit away.
typedef WarpPaths = ({
  String directory,
  String account,
  String privateKey,
  String route,
});

/// In the container's own directory, so migration and a remade container
/// carry the WARP account along with the server's own keys.
WarpPaths warpPathsOf(DockerContainer container) {
  final directory = '${containerDirectoryOf(container)}/warp';
  return (
    directory: directory,
    account: '$directory/account.json',
    privateKey: '$directory/private.key',
    route: '$directory/route.json',
  );
}

const String xrayWarpOutboundTag = 'verqis-warp';
const String xrayWarpInboundTag = 'verqis-warp-in';
const int xrayWarpSocksPort = 9060;

/// Outside `awg*` and `hop0`, which the entrances and the chain take.
const String warpInterface = 'warp0';

/// How `curl` in the container reaches WARP: XRay through the inbound that
/// leads there alone, a tunnel container by the interface.
String warpCurlRouteOf(DockerContainer container) =>
    container == DockerContainer.xray
    ? '--socks5-hostname 127.0.0.1:$xrayWarpSocksPort'
    : '--interface $warpInterface';

/// Matched with `domain:`, which takes the name and every name under it.
const Map<CheckedService, List<String>> warpServiceDomains = {
  CheckedService.chatGpt: [
    'openai.com',
    'chatgpt.com',
    'chat.com',
    'oaistatic.com',
    'oaiusercontent.com',
    'sora.com',
  ],
  CheckedService.claude: [
    'anthropic.com',
    'claude.ai',
    'claude.com',
    'claudeusercontent.com',
  ],
  CheckedService.gemini: [
    'gemini.google.com',
    'aistudio.google.com',
    'makersuite.google.com',
    'notebooklm.google.com',
    'generativelanguage.googleapis.com',
  ],
  CheckedService.youTubePremium: [
    'youtube.com',
    'youtu.be',
    'youtube-nocookie.com',
    'youtubei.googleapis.com',
    'googlevideo.com',
    'ytimg.com',
    'ggpht.com',
  ],
  CheckedService.netflix: [
    'netflix.com',
    'netflix.net',
    'nflxvideo.net',
    'nflximg.net',
    'nflximg.com',
    'nflxext.com',
    'nflxso.net',
  ],
  CheckedService.spotify: [
    'spotify.com',
    'spotifycdn.com',
    'spotifycdn.net',
    'scdn.co',
    'pscdn.co',
    'spoti.fi',
  ],
};

/// The port WARP's peers listen on when the registration names none.
const int _warpPort = 2408;

/// One WARP device and the services sent through it.
@immutable
final class WarpRoute {
  const WarpRoute({
    required this.secretKey,
    required this.addresses,
    required this.peerPublicKey,
    required this.endpoint,
    required this.reserved,
    required this.services,
  });

  final String secretKey;
  final List<String> addresses;
  final String peerPublicKey;
  final String endpoint;

  /// Three bytes of the device's `client_id`, which WARP expects in every
  /// packet header.
  final List<int> reserved;

  final Set<CheckedService> services;

  List<String> get domains => [
    for (final name in warpNamesOf(services)) 'domain:$name',
  ];

  WarpRoute withServices(Set<CheckedService> chosen) => WarpRoute(
    secretKey: secretKey,
    addresses: addresses,
    peerPublicKey: peerPublicKey,
    endpoint: endpoint,
    reserved: reserved,
    services: chosen,
  );

  String encode() =>
      '${jsonEncode(<String, Object?>{
        'secretKey': secretKey,
        'addresses': addresses,
        'peerPublicKey': peerPublicKey,
        'endpoint': endpoint,
        'reserved': reserved,
        'services': [for (final service in CheckedService.values)
          if (services.contains(service)) service.name],
      })}\n';

  /// Null for anything short of a route the core would load with a service.
  static WarpRoute? decode(String text) {
    final json = decodeJsonObject(text);
    if (json == null) return null;
    final services = decodeWarpServices(readStringList(json, 'services'));
    final reserved = switch (json['reserved']) {
      final List<Object?> bytes => [
        for (final byte in bytes)
          if (byte is int && byte >= 0 && byte < 256) byte,
      ],
      _ => const <int>[],
    };
    final route = (
      readString(json, 'secretKey'),
      readStringList(json, 'addresses'),
      readString(json, 'peerPublicKey'),
      readString(json, 'endpoint'),
    );
    if (route
        case (
          final String secretKey,
          final List<String> addresses,
          final String peerPublicKey,
          final String endpoint,
        )
        when addresses.isNotEmpty &&
            services.isNotEmpty &&
            reserved.length == 3) {
      return WarpRoute(
        secretKey: secretKey,
        addresses: addresses,
        peerPublicKey: peerPublicKey,
        endpoint: endpoint,
        reserved: reserved,
        services: services,
      );
    }
    return null;
  }
}

/// Each name stands for itself and every name under it.
List<String> warpNamesOf(Set<CheckedService> services) => [
  for (final service in CheckedService.values)
    if (services.contains(service)) ...?warpServiceDomains[service],
];

Set<CheckedService> decodeWarpServices(Iterable<String> names) => {
  for (final name in names) ?enumNamed(CheckedService.values, name),
};

/// Reads the answer of WARP's registration as wgcf does: the peer's IPv4
/// with its first port, or 2408 when none is named. Null when it lacks a
/// field the outbound needs.
WarpRoute? warpRouteOfAccount(
  String account,
  String privateKey, {
  required Set<CheckedService> services,
}) {
  final json = decodeJsonObject(account);
  final secretKey = privateKey.trim();
  if (json == null || secretKey.isEmpty) return null;
  final config = readObject(json, 'config');
  final peer = readObjectList(config, 'peers').firstOrNull;
  final addresses = readObject(readObject(config, 'interface'), 'addresses');
  final peerPublicKey = peer == null ? null : readString(peer, 'public_key');
  final endpoint = peer == null
      ? null
      : _endpointOf(readObject(peer, 'endpoint'));
  final reserved = _reservedOf(readString(config, 'client_id'));
  if (peerPublicKey == null || endpoint == null || reserved == null) {
    return null;
  }
  final v4 = readString(addresses, 'v4');
  final v6 = readString(addresses, 'v6');
  if (v4 == null && v6 == null) return null;
  return WarpRoute(
    secretKey: secretKey,
    addresses: [
      ?(v4 == null ? null : '$v4/32'),
      ?(v6 == null ? null : '$v6/128'),
    ],
    peerPublicKey: peerPublicKey,
    endpoint: endpoint,
    reserved: reserved,
    services: services,
  );
}

String? _endpointOf(Map<String, Object?> endpoint) {
  final ports = endpoint['ports'];
  final port = switch (ports) {
    [final int first, ...] when first > 0 => first,
    _ => _warpPort,
  };
  if (readString(endpoint, 'v4') case final String v4) {
    return '${v4.split(':').first}:$port';
  }
  return readString(endpoint, 'host');
}

List<int>? _reservedOf(String? clientId) {
  if (clientId == null) return null;
  try {
    final bytes = base64.decode(base64.normalize(clientId));
    return bytes.length < 3 ? null : bytes.sublist(0, 3);
  } on FormatException {
    return null;
  }
}
