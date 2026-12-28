import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../data/config/config_keys.dart';
import '../../data/config/json_read.dart';
import '../../data/traffic/exit_names_probe.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_patch.dart';
import '../servers/servers_providers.dart';
import 'connection_providers.dart';

part 'exit_names_providers.g.dart';

const AppLogger _logger = AppLogger('dns');

/// Wired at the composition root only: a widget test that raises a tunnel
/// must not reach out.
@Riverpod(keepAlive: true)
ExitNamesProbe? exitNamesProbe(Ref ref) => null;

/// How long a server keeps names resolved on the device once its exit was
/// seen to stall on them.
const Duration namesOnDeviceFor = Duration(days: 1);

/// Asked once per settled XRay session: a request by host name failing twice
/// while the same one by address succeeds puts the server under
/// [namesOnDeviceFor]. A flag taken off by hand is not put back before the next.
@Riverpod(keepAlive: true)
Future<void> namesAtExitCheck(Ref ref) async {
  final probe = ref.watch(exitNamesProbeProvider);
  if (probe == null || !ref.watch(sessionSettledProvider)) return;
  if (await ref.watch(namesResolveUnderTunnelProvider.future) != true) return;
  if (!ref.mounted) return;

  final config = ref.read(runningTunnelConfigProvider);
  if (config == null || readObject(config, ConfigKeys.proxy).isNotEmpty) {
    return;
  }
  final protocol = VpnProtocol.fromWireName(
    readString(config, ConfigKeys.protocol) ?? '',
  );
  final server = ref.read(activeServerProvider);
  if (protocol == null ||
      !protocol.runsOnXray ||
      server == null ||
      server.id != readString(config, ConfigKeys.sessionServerId) ||
      server.namesOnDeviceAt(DateTime.now()) ||
      _handsOnionToTor(server)) {
    return;
  }

  if (!await _stallsOnNames(ref, probe)) return;
  await Future<void>.delayed(_confirmDelay);
  if (!ref.mounted || !await _stallsOnNames(ref, probe)) return;

  _logger.warning(
    'The exit stalls on names it is handed; the device resolves them for a '
    'day',
  );
  final until = DateTime.now().add(namesOnDeviceFor);
  final saved = await ref
      .read(serversControllerProvider.notifier)
      .edit(server.id, (stored) => stored.copyWith(namesOnDeviceUntil: until));
  if (saved case Failure(:final failure)) {
    _logger.failure('Resolving names on the device was not kept', failure);
  }
}

/// Resolving on the device would ask the session's resolver for every
/// `.onion` name before handing it to the server's Tor.
bool _handsOnionToTor(Server server) => server.tunnelContainers.any(
  (container) => container.hasPatch(ServerPatchId.torOnion),
);

/// One miss is no finding: the core may still be opening its way out.
const Duration _confirmDelay = Duration(seconds: 5);

Future<bool> _stallsOnNames(Ref ref, ExitNamesProbe probe) async {
  final answer = await probe();
  return ref.mounted && answer != null && !answer.byName && answer.byAddress;
}
