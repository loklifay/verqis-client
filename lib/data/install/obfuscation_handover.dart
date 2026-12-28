import 'dart:io';
import 'dart:typed_data';

import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/obfuscation_handover.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_patch.dart';
import '../config/obfuscation_handover_codec.dart';
import '../ssh/ssh_session.dart';
import 'patches/managed_rules_patch.dart';
import 'patches/tunnel_responder_patch.dart';
import 'server_patch.dart';

/// Lays the responder of [container] down with [prepared] as its prepared set,
/// none when null, and returns the record to keep. Rules an older client
/// answered with a responder of its own are laid again beside this one.
Future<ContainerConfig> layTunnelResponder({
  required SshSession session,
  required ContainerConfig container,
  required DockerContainer docker,
  String? prepared,
  ServerPatchRunner runner = const ServerPatchRunner(),
}) async {
  final settings = await runner.apply(
    const TunnelResponderPatch(),
    ServerPatchContext(
      session: session,
      container: container,
      docker: docker,
      settings: TunnelResponderPatch.request(prepared: prepared),
    ),
  );
  var laid = container.withPatch(ServerPatchId.tunnelResponder, settings);
  if (container.hasPatch(ServerPatchId.tunnelResponder) ||
      !container.hasPatch(ServerPatchId.managedRules)) {
    return laid;
  }
  final rules = await runner.apply(
    const ManagedRulesPatch(),
    ServerPatchContext(
      session: session,
      container: laid,
      docker: docker,
      settings: container.settingsOfPatch(ServerPatchId.managedRules),
    ),
  );
  laid = laid.withPatch(ServerPatchId.managedRules, rules);
  return laid;
}

/// The set the responder of [container] answers now, null when none is
/// prepared or the file does not read as one.
Future<Map<String, String>?> readPreparedObfuscation({
  required SshSession session,
  required DockerContainer container,
}) async {
  final text = await session.readTextFromContainer(
    container.wireName,
    TunnelResponderPatch.preparedPath(container.wireName),
  );
  if (text.trim().isEmpty) return null;
  return parsePreparedObfuscation(text);
}

/// The tunnel addresses that fetched the prepared set since it was laid.
Future<Set<String>> readObfuscationTakers({
  required SshSession session,
  required DockerContainer container,
}) async {
  final text = await session.readTextFromContainer(
    container.wireName,
    TunnelResponderPatch.takenPath(container.wireName),
  );
  return {
    for (final line in text.split('\n'))
      if (addressOfKernelHex(line.trim()) case final String address) address,
  };
}

/// An address as `/proc/net/tcp` and `tcp6` print it: the bytes of each 32-bit
/// word in host order, which on every server this runs on is little-endian.
String? addressOfKernelHex(String hex) {
  if (hex.length != 8 && hex.length != 32) return null;
  if (!RegExp(r'^[0-9A-Fa-f]+$').hasMatch(hex)) return null;
  final bytes = Uint8List(hex.length ~/ 2);
  for (var word = 0; word < hex.length ~/ 8; word++) {
    for (var index = 0; index < 4; index++) {
      final at = word * 8 + (3 - index) * 2;
      bytes[word * 4 + index] = int.parse(hex.substring(at, at + 2), radix: 16);
    }
  }
  final address = InternetAddress.fromRawAddress(bytes);
  final mapped =
      address.type == InternetAddressType.IPv6 &&
          bytes.sublist(0, 10).every((byte) => byte == 0) &&
          bytes[10] == 0xff &&
          bytes[11] == 0xff
      ? InternetAddress.fromRawAddress(bytes.sublist(12))
      : address;
  return mapped.address;
}

/// Where a key issued from [owned] fetches the next set: the responder's
/// address on the owner's record, since the issued container is built anew and
/// carries no patches. AmneziaWG only: nothing else has a set to switch.
ObfuscationSource? obfuscationSourceFor(ContainerConfig owned) =>
    owned.container?.protocol == VpnProtocol.awg
    ? TunnelResponderPatch.sourceOf(
        owned.settingsOfPatch(ServerPatchId.tunnelResponder),
      )
    : null;
