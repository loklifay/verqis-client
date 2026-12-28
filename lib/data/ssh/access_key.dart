/// Never touches `sshd_config`: turning password logins off can lock a person
/// out of their own machine.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:meta/meta.dart';
import 'package:pointycastle/digests/sha256.dart';

import '../../core/errors.dart';
import '../../domain/server/server.dart';
import '../platform/system_name.dart';
import 'host_checks.dart';
import 'private_key.dart';
import 'script_registry.dart';
import 'ssh_session.dart';
import 'ssh_wire.dart';

/// How this app recognises its own lines in `authorized_keys`.
const String accessKeyCommentPrefix = 'verqis@';

/// What older clients wrote. Their lines stay recognised as this app's.
const String _legacyAccessKeyCommentPrefix = 'amnezia-client@';

const String _keyType = 'ssh-ed25519';

const String _authorizedKeys = r'~/.ssh/authorized_keys';
const String _sshDirectory = r'~/.ssh';

/// A fixed name, not `mktemp`, which a stripped-down image may lack.
const String _scratchFile = r'~/.ssh/.authorized_keys.verqis';

typedef AccessKeyLogin = Future<SshSession> Function(
  ServerCredentials credentials,
);

@immutable
final class SshAccessKey {
  const SshAccessKey({required this.privateKeyPem, required this.publicLine});

  /// An `openssh-key-v1` document, the shape a pasted key already takes.
  final String privateKeyPem;

  /// Stored and removed verbatim.
  final String publicLine;
}

/// The device name is stripped to what fits a one-line comment.
String accessKeyComment([String? deviceName]) =>
    '$accessKeyCommentPrefix${_readableName(deviceName ?? systemName())}';

final RegExp _unprintable = RegExp(r'[^A-Za-z0-9 ._()-]');

String _readableName(String name) {
  final cleaned = name.replaceAll(_unprintable, ' ').trim();
  return cleaned.isEmpty ? 'device' : cleaned;
}

/// The device a line of ours was issued on, its comment past the prefix.
String accessKeyDevice(String publicLine) {
  for (final prefix in const [
    accessKeyCommentPrefix,
    _legacyAccessKeyCommentPrefix,
  ]) {
    final at = publicLine.indexOf(' $prefix');
    if (at >= 0) return publicLine.substring(at + prefix.length + 1).trim();
  }
  return '';
}

/// What `ssh-keygen -lf` prints: the unpadded base64 SHA-256 of the blob. Null
/// for a line with no readable blob.
String? sshKeyFingerprint(String publicLine) {
  final fields = publicLine.trim().split(' ');
  if (fields.length < 2) return null;
  final Uint8List blob;
  try {
    blob = base64.decode(fields[1]);
  } on FormatException {
    return null;
  }
  if (blob.isEmpty) return null;
  final digest = base64.encode(SHA256Digest().process(blob));
  return 'SHA256:${digest.replaceAll('=', '')}';
}

enum ServerAccessKeyState {
  issued,
  pasted,
  password;

  /// For the diagnostics bundle. Screens translate the same three answers.
  String get plainly => switch (this) {
    ServerAccessKeyState.issued => 'own key',
    ServerAccessKeyState.pasted => 'pasted key',
    ServerAccessKeyState.password => 'password',
  };
}

ServerAccessKeyState accessKeyStateOf(Server server) {
  if (!isPrivateKey(server.credentials?.secretData ?? '')) {
    return ServerAccessKeyState.password;
  }
  return server.accessKey == null
      ? ServerAccessKeyState.pasted
      : ServerAccessKeyState.issued;
}

/// On the UI isolate: one Ed25519 key costs less than spawning an isolate.
Future<SshAccessKey> generateSshAccessKey({required String comment}) async {
  final pair = await Ed25519().newKeyPair();
  final seed = await pair.extractPrivateKeyBytes();
  final publicKey = (await pair.extractPublicKey()).bytes;

  final public = SshWireWriter()
    ..writeUtf8(_keyType)
    ..writeString(publicKey);
  final private = SshWireWriter()
    ..writeUtf8(_keyType)
    ..writeString(publicKey)
    ..writeString(<int>[...seed, ...publicKey]);
  final publicBlob = public.takeBytes();

  return SshAccessKey(
    privateKeyPem: openSshPrivateKeyPem(
      publicBlob: publicBlob,
      privateBlob: private.takeBytes(),
      comment: comment,
    ),
    publicLine: '$_keyType ${base64.encode(publicBlob)} $comment',
  );
}

/// Appends and never rewrites: the file holds keys that are not ours. A line
/// already there is left alone.
Future<void> issueAccessKey({
  required SshSession session,
  required String publicLine,
}) async {
  final line = quoteForShell(publicLine);
  final result = await session.run('''
umask 077
mkdir -p $_sshDirectory || exit 1
chmod 700 $_sshDirectory || exit 1
touch $_authorizedKeys || exit 1
chmod 600 $_authorizedKeys || exit 1
grep -qxF $line $_authorizedKeys && exit 0
[ -s $_authorizedKeys ] && [ -n "\$(tail -c 1 $_authorizedKeys)" ] && printf '\\n' >> $_authorizedKeys
printf '%s\\n' $line >> $_authorizedKeys || exit 1
''');
  if (result.exitCode != 0) {
    throw const SshFailure(SshFailureReason.accessKeyRefused);
  }
}

/// A missing line or file is nothing to do. The rewrite is checked line for
/// line before it replaces the file, or a truncated write locks others out.
Future<void> removeAccessKey({
  required SshSession session,
  required String publicLine,
}) async {
  final line = quoteForShell(publicLine);
  final result = await session.run('''
[ -f $_authorizedKeys ] || exit 0
grep -qxF $line $_authorizedKeys || exit 0
kept=\$(grep -vxF $line $_authorizedKeys | wc -l)
grep -vxF $line $_authorizedKeys > $_scratchFile
if [ \$(wc -l < $_scratchFile) -eq \$kept ]; then
cat $_scratchFile > $_authorizedKeys || exit 1
else
rm -f $_scratchFile
exit 1
fi
rm -f $_scratchFile
''');
  if (result.exitCode != 0) {
    throw const SshFailure(SshFailureReason.accessKeyRefused);
  }
}

/// Lines this app could have written, remembered or not: a server restored
/// from an older backup has no mark while its line is still there.
Future<List<String>> readAccessKeyLines(SshSession session) async {
  final result = await session.run('''
[ -f $_authorizedKeys ] || exit 0
grep -F -e ${quoteForShell(accessKeyCommentPrefix)} -e ${quoteForShell(_legacyAccessKeyCommentPrefix)} $_authorizedKeys || true
''');
  return [
    for (final line in result.stdout.split('\n'))
      if (line.trim().isNotEmpty) line.trim(),
  ];
}

/// Proved by a second login: an append can succeed and still be refused by the
/// next login (`PubkeyAcceptedAlgorithms`, home permissions, SELinux). A failed
/// proof takes the line back off, or it would be a way in nobody knows about.
Future<SshAccessKey> issueAndVerifyAccessKey({
  required SshSession session,
  required ServerCredentials credentials,
  required AccessKeyLogin login,
  ScriptRegistry scripts = const ScriptRegistry(),
  String? deviceName,
}) async {
  final key = await generateSshAccessKey(comment: accessKeyComment(deviceName));
  await issueAccessKey(session: session, publicLine: key.publicLine);

  SshSession? proof;
  try {
    proof = await login(credentials.copyWith(secretData: key.privateKeyPem));
    await checkConnection(proof, scripts);
  } on AppFailure {
    await removeAccessKey(session: session, publicLine: key.publicLine);
    rethrow;
  } finally {
    await proof?.close();
  }
  return key;
}
