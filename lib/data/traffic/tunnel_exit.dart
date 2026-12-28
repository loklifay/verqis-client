import 'dart:async';
import 'dart:io';

import '../../core/errors.dart';
import '../../core/ip/subnet.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/server/server.dart';
import '../ssh/closed_keys.dart';
import '../ssh/ssh_session.dart';
import '../tunnel/tunnel_channel.dart';
import 'route_explainer.dart';

const AppLogger _logger = AppLogger('exit');

/// Where the session's own traffic came out, as the server saw it.
enum TunnelExit {
  throughServer,
  pastTunnel,

  /// Past the tunnel because the policy sends the server's own address there:
  /// the setting working, not a leak.
  pastByPolicy,

  /// No credentials, or a key still locked: no passphrase prompt may open
  /// mid-connection.
  noAccess,

  /// The session arrives from the bastion, whatever the device's path was.
  behindBastion,

  unanswered,
}

typedef ExitProbe = Future<TunnelExit> Function(Server server);

/// Opens a session to [server], runs [action] and closes it. The window and
/// the console each open it their own way.
typedef ServerSessionRunner = Future<T> Function<T>(
  Server server,
  Future<T> Function(SshSession session) action,
);

const String exitProbeCommand = r'echo "$SSH_CLIENT"; ip -o addr show';

const Duration _exitProbeTimeout = Duration(seconds: 20);

/// Through the tunnel the session arrives masqueraded to a container bridge,
/// so it is compared against every network of the machine.
Future<TunnelExit> probeTunnelExit(
  Server server, {
  required ServerSessionRunner withSession,
  required TunnelChannel channel,
}) async {
  final credentials = server.credentials;
  if (credentials == null || closedKeysOf(credentials).server) {
    return TunnelExit.noAccess;
  }
  if (credentials.jumpHost != null) return TunnelExit.behindBastion;

  try {
    final result = await withSession(
      server,
      (session) => session.run(exitProbeCommand),
    ).timeout(_exitProbeTimeout);
    final exit = readTunnelExit(result.stdout) ?? TunnelExit.unanswered;
    if (exit != TunnelExit.pastTunnel) return exit;
    return await _serverRoutedPast(channel, server)
        ? TunnelExit.pastByPolicy
        : TunnelExit.pastTunnel;
  } on AppFailure catch (failure) {
    _logger.failure(
      'The server was not reached to ask about the exit',
      failure,
    );
    return TunnelExit.unanswered;
  } on TimeoutException {
    _logger.warning('The server did not answer about the exit');
    return TunnelExit.unanswered;
  }
}

/// An engine that cannot say leaves the verdict a leak: that is the case the
/// warning is for.
Future<bool> _serverRoutedPast(TunnelChannel channel, Server server) async {
  final target = routeTargetOf(server.hostName);
  if (target == null) return false;
  try {
    final explanation = await RouteExplainer(channel).ask(target);
    return explanation?.verdicts.any(
          (verdict) => verdict.direction.leavesTunnel,
        ) ??
        false;
  } on AppFailure catch (failure) {
    _logger.failure('The engine was not asked about the server', failure);
    return false;
  }
}

/// Null without a client address or any network of the machine.
TunnelExit? readTunnelExit(String output) {
  final lines = output.split('\n');
  final client = _plainAddress(lines.first.trim().split(RegExp(r'\s+')).first);
  if (client == null) return null;

  final networks = [
    for (final line in lines.skip(1))
      if (_inetField.firstMatch(line)?.group(1) case final String network)
        network,
  ];
  if (networks.isEmpty) return null;

  return networks.any((network) => cidrContains(network, client))
      ? TunnelExit.throughServer
      : TunnelExit.pastTunnel;
}

final RegExp _inetField = RegExp(r'\sinet6?\s+(\S+)');

/// A dual-stack sshd reports an IPv4 peer as `::ffff:a.b.c.d`, which no IPv4
/// network of the machine would contain.
String? _plainAddress(String value) {
  final address = InternetAddress.tryParse(value);
  if (address == null) return null;
  const mapped = '::ffff:';
  final lower = value.toLowerCase();
  if (lower.startsWith(mapped)) {
    final inner = value.substring(mapped.length);
    if (InternetAddress.tryParse(inner)?.type == InternetAddressType.IPv4) {
      return inner;
    }
  }
  return address.address;
}
