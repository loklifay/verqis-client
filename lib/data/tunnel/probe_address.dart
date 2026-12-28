import 'dart:io';

typedef AddressLookup = Future<List<InternetAddress>> Function(String host);

/// The addresses of a server's name, and whether an encrypted resolver named
/// them for certain.
typedef ServerAddresses = ({List<InternetAddress> addresses, bool encrypted});

typedef ServerLookup = Future<ServerAddresses> Function(String host);

/// The first address of [host], whatever its family. Null for a name that
/// resolves to none.
Future<InternetAddress?> probeAddress(
  String host, {
  AddressLookup lookup = InternetAddress.lookup,
}) async {
  try {
    return (await lookup(host)).firstOrNull;
  } on SocketException {
    return null;
  }
}
