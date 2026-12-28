import 'dart:convert';
import 'dart:isolate';

import '../../core/logging/redaction.dart';
import '../../core/text/line_diff.dart';
import '../config/config_keys.dart';

/// Compared without case. The bare names are XRay's: the access `id`, an
/// account's `pass`, a WireGuard outbound's `secretKey`, mKCP's `seed`, and
/// XDRIVE's `secrets` and `template`, whose auth holds tokens of its own.
final Set<String> _secretFields = <String>{
  for (final field in <String>[
    ConfigKeys.clientPrivKey,
    ConfigKeys.pskKey,
    ConfigKeys.clientId,
    ConfigKeys.password,
    ConfigKeys.headerProtectionKey,
    WireGuardConfKeys.privateKey,
    WireGuardConfKeys.presharedKey,
    'key',
    'id',
    'pass',
    'secretKey',
    'seed',
    'secrets',
    'template',
  ])
    field.toLowerCase(),
};

final RegExp _secretLine = RegExp(
  r'^(\s*(?:PrivateKey|PresharedKey|PreSharedKey|HeaderProtectionKey)\s*=\s*)\S.*$',
  multiLine: true,
  caseSensitive: false,
);

/// Secrets are replaced whether or not streamer mode is on. Text documents are
/// opened first, since XRay's access lives inside its document string.
Map<String, Object?> readableTunnelConfig(Map<String, Object?> config) =>
    _readableMap(config, secret: false);

typedef ReadableText = ({String text, List<String> lines});

/// On another isolate: a site list runs to a megabyte. [path] narrows it to
/// one document inside, null when there is none there.
Future<ReadableText?> readableTunnelConfigText(
  Map<String, Object?> config, {
  List<String> path = const [],
}) => Isolate.run(() => _written(config, path));

typedef _ReadableChanges = ({String text, List<DiffLine> lines});

/// `changes` is null where the two differ too widely to read line by line.
typedef ReadableDrift = ({
  ReadableText running,
  ReadableText next,
  _ReadableChanges? changes,
});

/// Compared after redaction, so documents differing only in secrets show no
/// changes.
Future<ReadableDrift> readableTunnelConfigDrift(
  Map<String, Object?> running,
  Map<String, Object?> next,
) => Isolate.run(() {
  final before = _writtenOut(readableTunnelConfig(running));
  final after = _writtenOut(readableTunnelConfig(next));
  final lines = lineDiff(before.lines, after.lines);
  return (
    running: before,
    next: after,
    changes: lines == null
        ? null
        : (text: lines.map(_unifiedLine).join('\n'), lines: lines),
  );
});

ReadableText? _written(Map<String, Object?> config, List<String> path) {
  Object? document = readableTunnelConfig(config);
  for (final key in path) {
    if (document is! Map<String, Object?>) return null;
    document = document[key];
  }
  return document == null ? null : _writtenOut(document);
}

ReadableText _writtenOut(Object document) {
  final text = const JsonEncoder.withIndent('  ').convert(document);
  return (text: text, lines: text.split('\n'));
}

String _unifiedLine(DiffLine line) => switch (line.kind) {
  DiffLineKind.same => ' ${line.text}',
  DiffLineKind.removed => '-${line.text}',
  DiffLineKind.added => '+${line.text}',
  DiffLineKind.skipped => '...',
};

Map<String, Object?> _readableMap(
  Map<Object?, Object?> map, {
  required bool secret,
}) => <String, Object?>{
  for (final MapEntry(:key, :value) in map.entries)
    '$key': _readable(
      value,
      secret: secret || _secretFields.contains('$key'.toLowerCase()),
    ),
};

Object? _readable(Object? value, {required bool secret}) => switch (value) {
  Map() => _readableMap(value, secret: secret),
  List() => [for (final item in value) _readable(item, secret: secret)],
  String() when secret => value.isEmpty ? value : redactedPlaceholder,
  num() when secret => redactedPlaceholder,
  String() => switch (_document(value)) {
    final Map<String, Object?> document => _readableMap(
      document,
      secret: false,
    ),
    null => redactSecrets(
      value.replaceAllMapped(
        _secretLine,
        (match) => '${match.group(1)}$redactedPlaceholder',
      ),
    ),
  },
  _ => value,
};

Map<String, Object?>? _document(String text) {
  if (!text.trimLeft().startsWith('{')) return null;
  final Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException {
    return null;
  }
  return decoded is Map<String, Object?> ? decoded : null;
}
