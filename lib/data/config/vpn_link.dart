import 'dart:convert';
import 'dart:typed_data';

import 'qt_compression.dart';

const String _vpnLinkScheme = 'vpn://';

/// Registered beside `vpn://` by the installer and the manifest, and read the
/// same way. Links are still written as `vpn://`, which the original opens.
const String _ownLinkScheme = 'verqis://';

/// Accepts plain base64 and uncompressed payloads as well, which older builds
/// and third-party tools produce.
Uint8List? decodeVpnLink(String link) {
  final trimmed = link.trim();
  final body =
      (trimmed.startsWith(_ownLinkScheme)
              ? trimmed.substring(_ownLinkScheme.length)
              : trimmed.replaceFirst(_vpnLinkScheme, ''))
          .trim();
  if (body.isEmpty) return null;

  final Uint8List decoded;
  try {
    decoded = base64.decode(base64.normalize(body));
  } on FormatException {
    return null;
  }
  return qUncompress(decoded) ?? decoded;
}

String encodeVpnLink(List<int> payload) => vpnLinkOf(qCompress(payload));

/// The link of a payload [qCompress] has already been through.
String vpnLinkOf(List<int> compressed) {
  final encoded = base64Url.encode(compressed);
  return '$_vpnLinkScheme${encoded.replaceAll('=', '')}';
}
