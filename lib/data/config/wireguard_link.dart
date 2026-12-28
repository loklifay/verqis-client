import '../../core/ip/host_literal.dart';
import '../../core/errors.dart';
import '../../core/result.dart';

const String _scheme = 'wireguard://';

/// A `wireguard://` link spelled as a native `wg0.conf`.
typedef WireGuardLinkConf = ({String conf, String? name});

/// The link v2rayN and sing-box share one peer as: the private key as user
/// info, the peer and the interface in the query, the name as the fragment.
/// Null when [text] is not such a link.
Result<WireGuardLinkConf>? wireGuardLinkConf(String text) {
  if (!text.toLowerCase().startsWith(_scheme)) return null;
  const malformed = Result<WireGuardLinkConf>.failure(
    ConfigFailure(ConfigFailureReason.malformed),
  );
  final uri = Uri.tryParse(text);
  if (uri == null || uri.host.isEmpty || !uri.hasPort) return malformed;

  final query = _query(uri.query);
  // XRay's obfuscation of the stream, which a plain WireGuard peer has not.
  if (query.containsKey('fm')) {
    return const Result.failure(
      ConfigFailure(
        ConfigFailureReason.unsupportedProtocol,
        detail: 'WireGuard finalmask',
      ),
    );
  }
  // Cloudflare WARP routes by these three bytes, the engines here send zeros.
  if (!_zeroReserved(query['reserved'])) {
    return const Result.failure(
      ConfigFailure(ConfigFailureReason.unsupportedProtocol, detail: 'WARP'),
    );
  }

  final privateKey = _decoded(uri.userInfo);
  final publicKey = query['publickey'];
  final address = query['address'];
  if (privateKey == null ||
      privateKey.isEmpty ||
      publicKey == null ||
      address == null) {
    return malformed;
  }

  final conf = StringBuffer()
    ..writeln('[Interface]')
    ..writeln('PrivateKey = $privateKey')
    ..writeln('Address = $address');
  if (query['dns'] case final dns?) conf.writeln('DNS = $dns');
  if (query['mtu'] case final mtu?) conf.writeln('MTU = $mtu');
  conf
    ..writeln()
    ..writeln('[Peer]')
    ..writeln('PublicKey = $publicKey');
  if (query['presharedkey'] case final presharedKey?) {
    conf.writeln('PresharedKey = $presharedKey');
  }
  conf
    ..writeln('AllowedIPs = 0.0.0.0/0, ::/0')
    ..writeln('Endpoint = ${bracketedHost(uri.host)}:${uri.port}');

  final name = _decoded(uri.fragment);
  return Result.success((
    conf: conf.toString(),
    name: name == null || name.isEmpty ? null : name,
  ));
}

/// Read by hand: `Uri.queryParameters` turns an unescaped `+` of a base64 key
/// into a space.
Map<String, String> _query(String query) {
  final fields = <String, String>{};
  for (final pair in query.split('&')) {
    final separator = pair.indexOf('=');
    if (separator <= 0) continue;
    final value = _decoded(pair.substring(separator + 1))?.trim();
    if (value == null || value.isEmpty) continue;
    fields[pair.substring(0, separator).toLowerCase()] = value;
  }
  return fields;
}

String? _decoded(String text) {
  try {
    return Uri.decodeComponent(text);
  } on ArgumentError {
    return null;
  }
}

bool _zeroReserved(String? reserved) {
  if (reserved == null) return true;
  return reserved
      .split(',')
      .map((byte) => byte.trim())
      .every((byte) => byte.isEmpty || byte == '0');
}
