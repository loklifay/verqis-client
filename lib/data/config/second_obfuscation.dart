import '../../domain/protocol/protocol_config.dart';
import '../../domain/server/obfuscation_handover.dart';
import '../../domain/server/server.dart';
import 'awg_conf.dart';
import 'config_keys.dart';
import 'obfuscation_handover_codec.dart';
import 'protocol_codec.dart';

/// The server half as written, the client half rebuilt around it. Shared by
/// the rotation, the autotune and the second set, so the halves cannot
/// disagree.
ContainerConfig containerOnSet(
  ContainerConfig container,
  Map<String, Object?> settings,
) {
  final config = container.protocolConfig;
  final server = <String, Object?>{
    for (final entry in config.server.entries)
      if (!ConfigKeys.awgProtocolKeys.contains(entry.key))
        entry.key: entry.value,
    ...settings,
  };
  final client = config.client.isEmpty
      ? config.client
      : clientWithObfuscation(config.client, settings);

  return container.copyWith(
    protocolConfig: AwgProtocolConfig(
      server: server,
      client: client,
      clientConfig: client.isEmpty ? null : decodeWireGuardClient(client),
    ),
  );
}

/// [container] on its second set, with the set it carried kept as the second:
/// the way back if the server goes back. Null without a second set.
ContainerConfig? switchedObfuscation(ContainerConfig container) {
  final second = container.secondObfuscation;
  if (second == null) return null;
  if (container.protocolConfig case AwgProtocolConfig(:final client)) {
    final carried = obfuscationKeysOf(client);
    return containerOnSet(container, second.settings).copyWith(
      secondObfuscation: carried.isEmpty
          ? null
          : SecondObfuscation(settings: carried, prepared: false),
      clearSecondObfuscation: carried.isEmpty,
    );
  }
  return null;
}

/// What the container keeps after its responder answered [prepared], or said
/// it holds none ([prepared] null). Null where nothing changes. A set the
/// config already carries is the switch done.
ContainerConfig? afterPreparedAnswer(
  ContainerConfig container,
  Map<String, String>? prepared,
) {
  final second = container.secondObfuscation;
  if (prepared == null) {
    return second != null && second.prepared
        ? container.copyWith(clearSecondObfuscation: true)
        : null;
  }
  final carried = obfuscationKeysOf(container.protocolConfig.client);
  final sameAsCarried =
      carried.length == prepared.length &&
      carried.entries.every((entry) => prepared[entry.key] == entry.value);
  if (sameAsCarried) return null;
  final offered = SecondObfuscation(settings: prepared, prepared: true);
  return second == offered
      ? null
      : container.copyWith(secondObfuscation: offered);
}
