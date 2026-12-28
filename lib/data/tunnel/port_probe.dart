import 'dart:async';
import 'dart:io';

import '../install/port_reachability.dart';
import 'probe_address.dart';
import 'probe_result.dart';

/// Times the TCP handshake alone. The name is resolved first so a slow resolver
/// is not read as distance. A refusal is an answer too: the machine is there.
/// [until] drops the connection still being made.
Future<ProbeResult> probeSshPort({
  required String host,
  required int port,
  required Duration timeout,
  Future<void>? until,
  AddressLookup lookup = InternetAddress.lookup,
}) async {
  var cancelled = false;
  ConnectionTask<Socket>? connecting;
  unawaited(
    until?.then((_) {
      cancelled = true;
      connecting?.cancel();
    }),
  );
  final address = await probeAddress(host, lookup: lookup);
  if (address == null) return const ProbeUnaskable('name');
  if (cancelled) return const ProbeUnaskable('cancelled');

  final started = Stopwatch()..start();
  Timer? deadline;
  try {
    final task = connecting = await Socket.startConnect(address, port);
    if (cancelled) task.cancel();
    deadline = Timer(timeout, task.cancel);
    final socket = await task.socket;
    socket.destroy();
  } on SocketException catch (error) {
    if (cancelled) return const ProbeUnaskable('cancelled');
    if (!isConnectionRefused(error)) return const ProbeSilence();
  } finally {
    deadline?.cancel();
  }
  return ProbeAnswered(started.elapsed);
}
