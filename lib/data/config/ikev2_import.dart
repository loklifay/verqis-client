import 'dart:convert';
import 'dart:typed_data';

import '../../core/errors.dart';
import '../../core/result.dart';
import '../../domain/protocol/vpn_protocol.dart';
import 'config_keys.dart';
import 'json_read.dart';

/// strongSwan's Android profile, `.sswan`. The server always shows a
/// certificate there, so no type of it is a shared key.
abstract final class StrongSwanKeys {
  static const String name = 'name';
  static const String type = 'type';
  static const String remote = 'remote';
  static const String local = 'local';
  static const String address = 'addr';
  static const String id = 'id';
  static const String certificate = 'cert';
  static const String bundle = 'p12';
  static const String eapId = 'eap_id';
  static const String sharedSecret = 'shared_secret';

  static const String certificateType = 'ikev2-cert';
  static const String eapType = 'ikev2-eap';
}

/// The original's own shape, so its export reads the same server back.
Map<String, Object?> ikev2ServerJson(
  Map<String, Object?> client, {
  String? name,
}) {
  final json = <String, Object?>{
    ConfigKeys.containers: [
      <String, Object?>{
        ConfigKeys.container: DockerContainer.ipsec.wireName,
        VpnProtocol.ikev2.wireName: <String, Object?>{
          ConfigKeys.isThirdPartyConfig: true,
          ConfigKeys.lastConfig: jsonEncode(client),
        },
      },
    ],
    ConfigKeys.defaultContainer: DockerContainer.ipsec.wireName,
    ConfigKeys.hostName: readString(client, ConfigKeys.hostName) ?? '',
  };
  writeIfPresent(json, ConfigKeys.description, name);
  return json;
}

/// Base64 DER out of a DER file or a PEM one. Null for anything that is
/// neither.
String? certificateBase64(Uint8List bytes) {
  final text = utf8.decode(bytes, allowMalformed: true);
  final pem = _pemBody.firstMatch(text)?.group(1);
  if (pem != null) {
    final body = pem.replaceAll(RegExp(r'\s'), '');
    try {
      return base64Encode(base64Decode(body));
    } on FormatException {
      return null;
    }
  }
  return bytes.isNotEmpty && bytes.first == _derSequence
      ? base64Encode(bytes)
      : null;
}

final RegExp _pemBody = RegExp(
  r'-----BEGIN CERTIFICATE-----([A-Za-z0-9+/=\s]+)-----END CERTIFICATE-----',
);

const int _derSequence = 0x30;

bool isStrongSwanProfile(Map<String, Object?> json) =>
    (readString(json, StrongSwanKeys.type)?.startsWith('ikev2') ?? false) &&
    readString(
          readObject(json, StrongSwanKeys.remote),
          StrongSwanKeys.address,
        ) !=
        null;

/// What the profile leaves out — a password for its bundle, an EAP password —
/// is left out here too, and the IKEv2 screen asks for it.
Result<Map<String, Object?>> strongSwanServerJson(Map<String, Object?> json) {
  final type = readString(json, StrongSwanKeys.type) ?? '';
  final remote = readObject(json, StrongSwanKeys.remote);
  final local = readObject(json, StrongSwanKeys.local);
  final host = readString(remote, StrongSwanKeys.address);
  if (host == null) {
    return const Result.failure(ConfigFailure(ConfigFailureReason.malformed));
  }
  final client = <String, Object?>{ConfigKeys.hostName: host};
  switch (type) {
    case StrongSwanKeys.certificateType:
      writeIfPresent(
        client,
        ConfigKeys.cert,
        readString(local, StrongSwanKeys.bundle),
      );
      writeIfPresent(
        client,
        ConfigKeys.userName,
        readString(local, StrongSwanKeys.id),
      );
    case StrongSwanKeys.eapType:
      client[Ikev2Keys.auth] = Ikev2AuthNames.eap;
      writeIfPresent(
        client,
        Ikev2Keys.eapUser,
        readString(local, StrongSwanKeys.eapId),
      );
      writeIfPresent(
        client,
        Ikev2Keys.eapPassword,
        readString(local, StrongSwanKeys.sharedSecret),
      );
      writeIfPresent(
        client,
        Ikev2Keys.localId,
        readString(local, StrongSwanKeys.id),
      );
    default:
      return Result.failure(
        ConfigFailure(
          ConfigFailureReason.ikev2ProfileUnsupported,
          detail: type,
        ),
      );
  }
  writeIfPresent(
    client,
    Ikev2Keys.remoteId,
    readString(remote, StrongSwanKeys.id),
  );
  final certificate = readString(remote, StrongSwanKeys.certificate);
  if (certificate != null) {
    final Uint8List decoded;
    try {
      decoded = base64Decode(certificate.replaceAll(RegExp(r'\s'), ''));
    } on FormatException {
      return const Result.failure(ConfigFailure(ConfigFailureReason.malformed));
    }
    writeIfPresent(client, Ikev2Keys.serverCa, certificateBase64(decoded));
  }
  return Result.success(
    ikev2ServerJson(client, name: readString(json, StrongSwanKeys.name)),
  );
}
