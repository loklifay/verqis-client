import 'package:meta/meta.dart';

import 'vpn_protocol.dart';

/// Absent on an admin config, whose client part is generated on the server.
@immutable
final class WireGuardClientConfig {
  const WireGuardClientConfig({
    required this.hostName,
    required this.port,
    required this.clientIp,
    required this.clientPrivateKey,
    required this.serverPublicKey,
    this.clientPublicKey,
    this.presharedKey,
    this.allowedIps = const [],
    this.mtu,
    this.persistentKeepAlive,
  });

  final String hostName;
  final int port;
  final String clientIp;
  final String clientPrivateKey;
  final String serverPublicKey;
  final String? clientPublicKey;
  final String? presharedKey;
  final List<String> allowedIps;
  final String? mtu;
  final String? persistentKeepAlive;
}

/// Server keys flat in the object, the client half serialized into `last_config`.
/// Both are kept as they arrived, or unmodelled keys would vanish on export.
sealed class ProtocolConfig {
  const ProtocolConfig({required this.server, required this.client});

  final Map<String, Object?> server;
  final Map<String, Object?> client;

  /// Known even when the protocol itself is not.
  String get protocolName;

  bool get isConnectable => false;
}

final class AwgProtocolConfig extends ProtocolConfig {
  const AwgProtocolConfig({
    required super.server,
    required super.client,
    this.clientConfig,
  });

  final WireGuardClientConfig? clientConfig;

  @override
  String get protocolName => VpnProtocol.awg.wireName;

  @override
  bool get isConnectable => clientConfig != null;
}

final class WireGuardProtocolConfig extends ProtocolConfig {
  const WireGuardProtocolConfig({
    required super.server,
    required super.client,
    this.clientConfig,
  });

  final WireGuardClientConfig? clientConfig;

  @override
  String get protocolName => VpnProtocol.wireGuard.wireName;

  @override
  bool get isConnectable => clientConfig != null;
}

/// The ways into one XRay container: [main] is the document the access was
/// issued with, the others run beside it on the same server.
enum XrayEntrance { main, masque, xdrive }

/// The xray document is kept verbatim for the keys this port does not model.
@immutable
final class XrayClientConfig {
  const XrayClientConfig({
    required this.nativeConfig,
    this.localPort,
    this.clientId,
    this.entrances = const {},
    this.first = XrayEntrance.main,
  });

  final String nativeConfig;
  final String? localPort;
  final String? clientId;

  /// The documents of the entrances past [XrayEntrance.main] this access has.
  final Map<XrayEntrance, String> entrances;

  /// This device's choice of the entrance to connect through first.
  final XrayEntrance first;

  String? documentOf(XrayEntrance entrance) =>
      entrance == XrayEntrance.main ? nativeConfig : entrances[entrance];

  /// [first] where this access has it.
  XrayEntrance get chosen =>
      documentOf(first) == null ? XrayEntrance.main : first;

  XrayClientConfig copyWith({String? nativeConfig, XrayEntrance? first}) =>
      XrayClientConfig(
        nativeConfig: nativeConfig ?? this.nativeConfig,
        localPort: localPort,
        clientId: clientId,
        entrances: entrances,
        first: first ?? this.first,
      );

  /// [entrance] as the document a session runs, alone.
  XrayClientConfig? through(XrayEntrance entrance) =>
      switch (documentOf(entrance)) {
        final String document => XrayClientConfig(
          nativeConfig: document,
          localPort: localPort,
          clientId: clientId,
        ),
        null => null,
      };
}

final class XrayProtocolConfig extends ProtocolConfig {
  const XrayProtocolConfig({
    required super.server,
    required super.client,
    required this.protocolName,
    this.clientConfig,
  });

  final XrayClientConfig? clientConfig;

  /// The same engine, told apart only by the outbound in the document.
  @override
  final String protocolName;

  @override
  bool get isConnectable => clientConfig != null;
}

/// How the client proves itself, the server always shows a certificate.
sealed class Ikev2Auth {
  const Ikev2Auth();
}

/// A PKCS#12 bundle in base64. The original's container issues one with an
/// empty password and its CA inside.
final class Ikev2CertificateAuth extends Ikev2Auth {
  const Ikev2CertificateAuth({required this.bundle, this.password = ''});

  final String bundle;
  final String password;
}

/// EAP-MSCHAPv2, the only EAP method of Android's own client.
final class Ikev2EapAuth extends Ikev2Auth {
  const Ikev2EapAuth({required this.userName, required this.password});

  final String userName;
  final String password;
}

final class Ikev2PskAuth extends Ikev2Auth {
  const Ikev2PskAuth(this.secret);

  final String secret;
}

@immutable
final class Ikev2ClientConfig {
  const Ikev2ClientConfig({
    required this.hostName,
    required this.auth,
    this.localId,
    this.remoteId,
    this.serverCa,
  });

  final String hostName;
  final Ikev2Auth auth;

  /// Null lets Android take the address or the certificate for it.
  final String? localId;

  /// Null accepts what a pinned [serverCa] signed, or else names [hostName].
  final String? remoteId;

  /// Base64 DER, null trusts the device's own roots or the bundle's CA.
  final String? serverCa;
}

final class Ikev2ProtocolConfig extends ProtocolConfig {
  const Ikev2ProtocolConfig({
    required super.server,
    required super.client,
    this.clientConfig,
  });

  final Ikev2ClientConfig? clientConfig;

  @override
  String get protocolName => VpnProtocol.ikev2.wireName;

  @override
  bool get isConnectable => clientConfig != null;
}

/// Connectable as it stands: the policy and the bypass strategy decide the
/// session.
final class LocalProtocolConfig extends ProtocolConfig {
  const LocalProtocolConfig() : super(server: const {}, client: const {});

  @override
  String get protocolName => VpnProtocol.local.wireName;

  @override
  bool get isConnectable => true;
}

/// Survives import, storage and export untouched.
final class OpaqueProtocolConfig extends ProtocolConfig {
  const OpaqueProtocolConfig({
    required super.server,
    required super.client,
    required this.protocolName,
  });

  @override
  final String protocolName;
}
