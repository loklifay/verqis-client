import 'dart:io';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/traffic/dns_transport.dart';
import '../traffic/dns_transport_effect.dart';
import 'probe_address.dart';
import 'tunnel_channel.dart';

const AppLogger _logger = AppLogger('server-name');

const String _dohPath = '/dns-query';

/// The form the engines read: `tls://address[:port]` or
/// `https://address[:port]/dns-query`. Null for anything named by a name, since
/// asking the network for the resolver's own name is what this avoids.
String? encryptedResolverUrl(String text) {
  final uri = Uri.tryParse(text.trim());
  if (uri == null || uri.query.isNotEmpty || uri.userInfo.isNotEmpty) {
    return null;
  }
  final kind = switch (uri.scheme.toLowerCase()) {
    'tls' when uri.path.isEmpty => DnsTransport.tls,
    'https' when uri.path.isEmpty || uri.path == _dohPath => DnsTransport.https,
    _ => null,
  };
  final address = InternetAddress.tryParse(uri.host);
  if (kind == null || address == null || !resolverCanBeEncrypted(uri.host)) {
    return null;
  }
  return _url(kind, address, uri.hasPort ? uri.port : kind.port);
}

String _url(DnsTransport kind, InternetAddress address, int port) {
  final host = address.type == InternetAddressType.IPv6
      ? '[${address.address}]'
      : address.address;
  return kind == DnsTransport.https
      ? 'https://$host:$port$_dohPath'
      : 'tls://$host:$port';
}

/// What the engines ask for the server's own name before their built-in
/// resolvers: [provided] by a subscription first, then the device's DNS when it
/// is encrypted and named by address. QUIC has no engine past the tunnel here.
List<String> serverResolverUrls({
  List<String> provided = const [],
  required List<String> resolvers,
  required DnsTransport transport,
}) {
  final urls = <String>{
    for (final text in provided) ?encryptedResolverUrl(text),
    if (transport == DnsTransport.tls || transport == DnsTransport.https)
      for (final resolver in resolvers)
        if (InternetAddress.tryParse(resolver.trim()) case final address?
            when resolverCanBeEncrypted(resolver))
          _url(transport, address, transport.port),
  };
  return urls.toList();
}

/// The server's addresses as a session would find them, the network's resolver
/// only where no encrypted one answered, so a choice made here matches the one
/// the engine makes.
Future<ServerAddresses> lookupServer(
  TunnelChannel channel,
  String host,
  List<String> resolvers, {
  required bool onDesktop,
}) async {
  if (InternetAddress.tryParse(host) case final address?) {
    return (addresses: [address], encrypted: false);
  }
  try {
    final found = await channel.resolveServer(host, resolvers);
    if (found.isNotEmpty) {
      // The desktop service asks the network by itself and does not say so.
      return (addresses: found, encrypted: !onDesktop);
    }
  } on AppFailure catch (failure) {
    _logger.failure(
      'No encrypted resolver answered; asking the network',
      failure,
    );
  }
  return (addresses: await InternetAddress.lookup(host), encrypted: false);
}
