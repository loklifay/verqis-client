import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/logging/app_logger.dart';

const AppLogger _logger = AppLogger('dns');

/// One request to the same address, once naming the host and once not.
typedef ExitNamesAnswer = ({bool byName, bool byAddress});

/// Null where the host's name did not resolve: that is the names probe's
/// finding, not this one's.
typedef ExitNamesProbe = Future<ExitNamesAnswer?> Function();

/// The host the XRay probe already asks, so the check contacts no one new.
const String exitNamesHost = 'www.gstatic.com';

const Duration _timeout = Duration(seconds: 8);

/// Plain HTTP, so each socket can be closed at the deadline. Only a name the
/// core's sniffing reads off `Host` reaches the server as a name.
Future<ExitNamesAnswer?> probeExitNames() async {
  final List<InternetAddress> addresses;
  try {
    addresses = await InternetAddress.lookup(
      exitNamesHost,
      type: InternetAddressType.IPv4,
    ).timeout(_timeout);
  } on TimeoutException {
    return null;
  } on SocketException {
    return null;
  }
  if (addresses.isEmpty) return null;
  final address = addresses.first;
  final (byName, byAddress) = await (
    _answers(address, exitNamesHost),
    _answers(address, address.address),
  ).wait;
  return (byName: byName, byAddress: byAddress);
}

Future<bool> _answers(InternetAddress address, String host) async {
  final Socket socket;
  try {
    socket = await Socket.connect(address, 80, timeout: _timeout);
  } on SocketException catch (error) {
    _logger.info('The check of names at the exit did not connect: $error');
    return false;
  }
  try {
    socket.add(
      ascii.encode(
        'GET /generate_204 HTTP/1.1\r\nHost: $host\r\n'
        'Connection: close\r\n\r\n',
      ),
    );
    await socket.flush().timeout(_timeout);
    final head = <int>[];
    await for (final chunk in socket.timeout(_timeout)) {
      head.addAll(chunk);
      if (head.length >= _status.length) break;
    }
    return head.length >= _status.length &&
        String.fromCharCodes(head.take(_status.length)) == _status;
  } on TimeoutException {
    return false;
  } on SocketException {
    return false;
  } finally {
    socket.destroy();
  }
}

const String _status = 'HTTP/';
