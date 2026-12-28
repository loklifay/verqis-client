import 'dart:io';

typedef PortProbe = Future<bool> Function(int port);

/// Loopback even for the sharing mode: binding every interface would raise a
/// Windows firewall prompt.
Future<bool> loopbackPortIsFree(int port) async {
  try {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
    await socket.close();
    return true;
  } on SocketException {
    return false;
  }
}

typedef PortPicker = Future<int?> Function();

/// A loopback port the system had free a moment ago, not reserved. Null when it
/// gave none.
Future<int?> freeLoopbackPort() async {
  try {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    return port;
  } on SocketException {
    return null;
  }
}

/// Whether anything accepts on [host] at [port], a loopback address or
/// `localhost`. A bind can succeed beside a listener on every interface, so
/// this dials, and a refusal comes back at once.
Future<bool> listensOnLoopback(
  String host,
  int port, {
  Duration timeout = const Duration(seconds: 1),
}) async {
  final addresses = host.toLowerCase() == 'localhost'
      ? [InternetAddress.loopbackIPv6, InternetAddress.loopbackIPv4]
      : [
          if (InternetAddress.tryParse(host) case final address?
              when address.isLoopback)
            address,
        ];
  final answers = await Future.wait([
    for (final address in addresses) _accepts(address, port, timeout),
  ]);
  return answers.contains(true);
}

Future<bool> _accepts(
  InternetAddress address,
  int port,
  Duration timeout,
) async {
  try {
    final socket = await Socket.connect(address, port, timeout: timeout);
    socket.destroy();
    return true;
  } on SocketException {
    return false;
  }
}
