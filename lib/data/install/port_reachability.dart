import 'dart:io';
import 'dart:math';

import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'port_reachability.g.dart';

enum PortReachability {
  open,

  /// The forwarding works, but nothing listens behind it.
  refused,

  unreachable,

  /// Something on the way accepts every port, so the check is meaningless here.
  answeredByNetwork,
}

typedef SocketConnect = Future<Socket> Function(
  String host,
  int port, {
  Duration? timeout,
});

typedef PortProbe = Future<PortReachability> Function(String host, int port);

/// Knocks from this device, since the server's own traffic never meets the
/// `PREROUTING` rule. Some networks complete every handshake themselves, so an
/// open port is checked against two control ports that nobody opened.
Future<PortReachability> probePort(
  String host,
  int port, {
  Duration timeout = const Duration(seconds: 5),
  List<int>? controlPorts,
  SocketConnect connect = Socket.connect,
}) async {
  final reachability = await _knock(connect, host, port, timeout);
  if (reachability != PortReachability.open) return reachability;

  for (final control in controlPorts ?? _controlsFor(port)) {
    if (await _knock(connect, host, control, timeout) !=
        PortReachability.open) {
      return PortReachability.open;
    }
  }
  return PortReachability.answeredByNetwork;
}

/// Random ephemeral ports: a fixed pair would sooner or later be a service.
List<int> _controlsFor(int port) {
  final random = Random();
  final controls = <int>{};
  while (controls.length < 2) {
    final candidate = 49152 + random.nextInt(65535 - 49152);
    if (candidate != port) controls.add(candidate);
  }
  return controls.toList();
}

Future<PortReachability> _knock(
  SocketConnect connect,
  String host,
  int port,
  Duration timeout,
) async {
  try {
    final socket = await connect(host, port, timeout: timeout);
    await socket.close();
    socket.destroy();
    return PortReachability.open;
  } on SocketException catch (error) {
    return isConnectionRefused(error)
        ? PortReachability.refused
        : PortReachability.unreachable;
  }
}

/// By error code, never by the localized message: 111 on Linux, 61 on Apple,
/// and on Windows both 1225, which Dart surfaces, and WinSock's 10061.
bool isConnectionRefused(SocketException error) {
  const Set<int> refusals = {111, 61, 1225, 10061};
  return refusals.contains(error.osError?.errorCode);
}

@Riverpod(keepAlive: true)
PortProbe portProbe(Ref ref) => probePort;
