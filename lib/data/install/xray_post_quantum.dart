import 'dart:convert';

import '../../core/errors.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../config/json_read.dart';
import '../config/xray_settings.dart';
import '../ssh/ssh_session.dart';
import 'container_paths.dart';

/// What each side of an XRay config carries for the post-quantum options.
/// Null where an option is off. XDRIVE takes no VLESS without encryption, so it
/// has the pair whatever the main entrance does.
typedef XrayPostQuantumKeys = ({
  String? mldsa65Seed,
  String? mldsa65Verify,
  String? vlessDecryption,
  String? vlessEncryption,
  String? xdriveDecryption,
  String? xdriveEncryption,
});

/// Kept in files beside the X25519 pair and made by the core in the container
/// the first time an option asks. Without the files, a key [onServer] already
/// carries is taken over, so its clients keep connecting.
Future<XrayPostQuantumKeys> xrayPostQuantumKeys(
  SshSession session,
  DockerContainer container,
  Map<String, Object?> settings, {
  Map<String, Object?>? onServer,
  bool withXdrive = false,
}) async {
  final paths = xrayContainerPaths;
  final inbound = readObjectList(onServer ?? const {}, 'inbounds').firstOrNull;
  final encrypted = xrayWantsVlessEncryption(settings);

  final files = [
    if (xrayWantsMldsa65(settings)) ...[paths.mldsa65Seed, paths.mldsa65Verify],
    if (encrypted || withXdrive) ...[
      paths.vlessDecryption,
      paths.vlessEncryption,
    ],
  ];
  final stored = Map<String, String>.fromIterables(
    files,
    await session.readTextsFromContainer(container.wireName, files),
  );

  final mldsa65 = await _pair(
    session,
    container,
    stored,
    firstPath: paths.mldsa65Seed,
    secondPath: paths.mldsa65Verify,
    make: () => _mldsa65(session, container, _seedOn(inbound)),
  );
  final vless = await _pair(
    session,
    container,
    stored,
    firstPath: paths.vlessDecryption,
    secondPath: paths.vlessEncryption,
    make: () => _vless(session, container, _decryptionOn(inbound)),
  );
  return (
    mldsa65Seed: mldsa65?.$1,
    mldsa65Verify: mldsa65?.$2,
    vlessDecryption: encrypted ? vless?.$1 : null,
    vlessEncryption: encrypted ? vless?.$2 : null,
    xdriveDecryption: withXdrive ? vless?.$1 : null,
    xdriveEncryption: withXdrive ? vless?.$2 : null,
  );
}

/// The two halves are made together, so both files or neither. Null for a pair
/// [stored] was not read for.
Future<(String, String)?> _pair(
  SshSession session,
  DockerContainer container,
  Map<String, String> stored, {
  required String firstPath,
  required String secondPath,
  required Future<(String, String)?> Function() make,
}) async {
  final first = stored[firstPath]?.trim();
  final second = stored[secondPath]?.trim();
  if (first == null || second == null) return null;
  if (first.isNotEmpty && second.isNotEmpty) return (first, second);

  final made = await make();
  if (made == null) {
    throw const ServerFailure(ServerFailureReason.xrayCoreTooOld);
  }
  await session.uploadTextToContainer(
    container.wireName,
    '${made.$1}\n',
    firstPath,
  );
  await session.uploadTextToContainer(
    container.wireName,
    '${made.$2}\n',
    secondPath,
  );
  return made;
}

Future<(String, String)?> _mldsa65(
  SshSession session,
  DockerContainer container,
  String? seed,
) async => parseXrayMldsa65(
  await _core(
    session,
    container,
    seed == null ? 'xray mldsa65' : 'xray mldsa65 -i $seed',
  ),
);

Future<(String, String)?> _vless(
  SshSession session,
  DockerContainer container,
  String? decryption,
) async {
  final key = decryption == null ? null : xrayVlessServerKeyOf(decryption);
  if (decryption == null || key == null) {
    return parseXrayVlessEncryption(
      await _core(session, container, 'xray vlessenc'),
    );
  }
  final client = switch (key.kind) {
    XrayVlessAuthentication.mlkem768 => _line(
      await _core(session, container, 'xray mlkem768 -i ${key.value}'),
      'Client',
    ),
    XrayVlessAuthentication.x25519 => _line(
      await _core(session, container, 'xray x25519 -i ${key.value}'),
      'Password (PublicKey)',
    ),
  };
  if (client == null) return null;
  return (decryption, xrayVlessEncryptionFor(decryption, client));
}

Future<String> _core(
  SshSession session,
  DockerContainer container,
  String command,
) async =>
    (await session.run('sudo docker exec -i ${container.wireName} $command'))
        .stdout;

String? _seedOn(Map<String, Object?>? inbound) => readString(
  readObject(
    readObject(inbound ?? const {}, 'streamSettings'),
    'realitySettings',
  ),
  'mldsa65Seed',
);

String? _decryptionOn(Map<String, Object?>? inbound) {
  final decryption = readString(
    readObject(inbound ?? const {}, 'settings'),
    'decryption',
  );
  return decryption == null || decryption == 'none' ? null : decryption;
}

String? _line(String output, String label) => RegExp(
  '^${RegExp.escape(label)}:\\s*(\\S+)',
  multiLine: true,
).firstMatch(output)?.group(1);

/// `Seed: ...` and `Verify: ...`, as `xray mldsa65` prints them since 25.7.
(String, String)? parseXrayMldsa65(String output) {
  final seed = _line(output, 'Seed');
  final verify = _line(output, 'Verify');
  if (seed == null || verify == null) return null;
  return (seed, verify);
}

/// `xray vlessenc` prints an X25519 pair, then an ML-KEM-768 one. Only the
/// second authenticates post-quantum.
(String, String)? parseXrayVlessEncryption(String output) {
  final start = output.indexOf('ML-KEM-768');
  if (start < 0) return null;
  final block = output.substring(start);
  final decryption = RegExp(r'"decryption":\s*"(mlkem768x25519plus\.[^"]+)"')
      .firstMatch(block);
  final encryption = RegExp(r'"encryption":\s*"(mlkem768x25519plus\.[^"]+)"')
      .firstMatch(block);
  if (decryption == null || encryption == null) return null;
  return (decryption.group(1)!, encryption.group(1)!);
}

enum XrayVlessAuthentication { x25519, mlkem768 }

/// The server key in a `decryption`, by the core's own rule: a segment of
/// twenty characters or more past the third is a key, a shorter one padding.
/// Null for more than one key, which a single client key cannot answer.
({String value, XrayVlessAuthentication kind})? xrayVlessServerKeyOf(
  String decryption,
) {
  final segments = decryption.split('.');
  if (segments.length < 4 || segments.first != 'mlkem768x25519plus') {
    return null;
  }
  final keys = segments.skip(3).where((segment) => segment.length >= 20);
  if (keys.length != 1) return null;
  final key = keys.single;
  final List<int> bytes;
  try {
    bytes = base64Url.decode(base64Url.normalize(key));
  } on FormatException {
    return null;
  }
  return switch (bytes.length) {
    64 => (value: key, kind: XrayVlessAuthentication.mlkem768),
    32 => (value: key, kind: XrayVlessAuthentication.x25519),
    _ => null,
  };
}

/// The client half the core pairs with [decryption]: the same mode, and a
/// resumed handshake only where the server keeps tickets at all.
String xrayVlessEncryptionFor(String decryption, String clientKey) {
  final segments = decryption.split('.');
  final ticket = segments[2].replaceAll('s', '').split('-').first;
  final rtt = (int.tryParse(ticket) ?? 0) > 0 ? '0rtt' : '1rtt';
  return 'mlkem768x25519plus.${segments[1]}.$rtt.$clientKey';
}
