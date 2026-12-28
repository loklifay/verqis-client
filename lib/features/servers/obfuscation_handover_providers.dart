import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../data/config/config_keys.dart';
import '../../data/config/json_read.dart';
import '../../data/config/obfuscation_handover_codec.dart';
import '../../data/config/second_obfuscation.dart';
import '../../data/subscription/managed_rules_fetch.dart';
import '../../domain/server/server.dart';
import '../home/connection_providers.dart';
import 'servers_providers.dart';

part 'obfuscation_handover_providers.g.dart';

const AppLogger _logger = AppLogger('obfuscation');

typedef ResponderFetch = Future<ResponderAnswer> Function(Uri uri);

/// Wired at the composition root only: a widget test that raises a tunnel
/// must not reach out.
@Riverpod(keepAlive: true)
ResponderFetch? obfuscationFetch(Ref ref) => null;

/// Asked once a session of a key that carries the mark has settled. The set
/// its server prepared becomes the container's second one, tried by the
/// fallback. A server holding none takes it away, a silent one changes nothing.
@Riverpod(keepAlive: true)
Future<void> obfuscationArrival(Ref ref) async {
  final fetch = ref.watch(obfuscationFetchProvider);
  if (fetch == null || !ref.watch(sessionSettledProvider)) return;
  final config = ref.watch(runningTunnelConfigProvider);
  if (config == null) return;
  final serverId = readString(config, ConfigKeys.sessionServerId);
  final containerName = readString(config, ConfigKeys.sessionContainer);
  if (serverId == null || containerName == null) return;
  final source = _containerOf(ref, serverId, containerName)?.obfuscationSource;
  if (source == null) return;

  final answer = await fetch(source.uriOf(containerName));
  if (!ref.mounted) return;
  if (answer is ResponderSilent) return;
  final prepared = switch (answer) {
    ResponderFound(:final body) => parsePreparedObfuscation(body),
    ResponderAbsent() || ResponderSilent() => null,
  };
  if (answer is ResponderFound && prepared == null) {
    _logger.warning('The prepared obfuscation set does not read as one');
    return;
  }

  final server = ref
      .read(serversControllerProvider)
      .value
      ?.servers
      .withId(serverId);
  final container = server?.tunnelContainerNamed(containerName);
  if (server == null || container == null) return;
  final kept = afterPreparedAnswer(container, prepared);
  if (kept == null) return;
  final saved = await ref
      .read(serversControllerProvider.notifier)
      .replace(server.withContainer(kept));
  if (saved case Failure(:final failure)) {
    _logger.warning('The prepared obfuscation set was not kept: $failure');
  }
}

ContainerConfig? _containerOf(Ref ref, String serverId, String containerName) =>
    ref
        .read(serversControllerProvider)
        .value
        ?.servers
        .withId(serverId)
        ?.tunnelContainerNamed(containerName);
