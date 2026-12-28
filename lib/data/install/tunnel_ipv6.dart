import 'dart:io';
import 'dart:typed_data';

import '../../domain/protocol/vpn_protocol.dart';
import '../ssh/ssh_session.dart';
import 'container_paths.dart';

/// The interface's global IPv6 address, or null on an IPv4-only server. Asked
/// of the server, since it may have been patched by hand.
Future<String?> serverTunnelIpv6({
  required SshSession session,
  required DockerContainer container,
}) async {
  final runtime = await session.runtime();
  final result = await session.run(
    '${runtime.exec(container.wireName)} '
    '${runtime.ipv6Shown(containerPathsOf(container).interface)}',
  );
  return runtime.globalIpv6Of(result.stdout);
}

/// The low 32 bits carry the client's IPv4 address, so no second counter is
/// needed. Null for a prefix longer than `/96`.
String? clientIpv6For({
  required String serverAddress,
  required String clientIpv4,
}) {
  final parts = serverAddress.split('/');
  final network = InternetAddress.tryParse(parts.first.trim());
  final client = InternetAddress.tryParse(clientIpv4.trim());
  if (network?.type != InternetAddressType.IPv6 ||
      client?.type != InternetAddressType.IPv4) {
    return null;
  }

  final prefix = parts.length == 2 ? int.tryParse(parts[1].trim()) : 64;
  if (prefix == null || prefix < 0 || prefix > 96) return null;

  final bytes = Uint8List.fromList(network!.rawAddress);
  for (var index = 0; index < bytes.length; index++) {
    final bits = prefix - index * 8;
    if (bits >= 8) continue;
    bytes[index] &= bits <= 0 ? 0 : (0xFF << (8 - bits)) & 0xFF;
  }
  bytes.setRange(12, 16, client!.rawAddress);
  return InternetAddress.fromRawAddress(bytes).address;
}
