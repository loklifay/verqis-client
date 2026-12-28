import 'dart:convert';

import 'package:meta/meta.dart';

import '../../core/collections.dart';
import '../../core/errors.dart';
import '../../core/ids.dart';
import '../../core/result.dart';
import '../storage/secure_store.dart';
import 'json_read.dart';
import 'xray_settings.dart';

/// The original's key and record shape, so the sets travel between the two
/// through a backup.
const String savedXraySetsKey = 'Xray/savedConfigs';

/// The original's file and settings shape: `serverConfig` nests the transport
/// knobs, `xmux` and `xPadding` inside `xhttp`.
abstract final class _FileKeys {
  static const String id = 'id';
  static const String name = 'displayName';
  static const String createdAt = 'createdAt';
  static const String serverConfig = 'serverConfig';
  static const String settingsVersion = 'xray_settings_version';
  static const String xhttp = 'xhttp';
  static const String mkcp = 'mkcp';
  static const String xmux = 'xmux';
  static const String xPadding = 'xPadding';
}

/// The original writes this version with every snapshot.
const int _settingsVersion = 2;

const List<String> _topKeys = <String>[
  XraySettingKeys.site,
  XraySettingKeys.security,
  XraySettingKeys.flow,
  XraySettingKeys.sni,
  XraySettingKeys.alpn,
  XraySettingKeys.transport,
];

const List<String> _xhttpKeys = <String>[
  XraySettingKeys.xhttpMode,
  XraySettingKeys.xhttpHost,
  XraySettingKeys.xhttpPath,
  XraySettingKeys.xhttpUplinkMethod,
  XraySettingKeys.xhttpDisableGrpc,
  XraySettingKeys.xhttpDisableSse,
  ...XraySettingKeys.xhttpFineTuning,
];

const List<String> _mkcpKeys = <String>[
  XraySettingKeys.mkcpTti,
  XraySettingKeys.mkcpUplinkCapacity,
  XraySettingKeys.mkcpDownlinkCapacity,
  XraySettingKeys.mkcpMtu,
  XraySettingKeys.mkcpCwndMultiplier,
  XraySettingKeys.mkcpMaxSendingWindow,
];

/// What a set carries, in the form's order: every server knob but the port,
/// which rebuilds the container, and the ML-DSA-65 and VLESS Encryption
/// switches, whose keys belong to one server. The fingerprint is left out too.
const List<String> _xraySetKeys = <String>[
  ..._topKeys,
  ..._xhttpKeys,
  ..._mkcpKeys,
  ...XraySettingKeys.xPaddingKeys,
  ...XraySettingKeys.xmuxKeys,
];

/// Strings and switches only. An empty flow is the original's «no flow».
Object? _setValue(String key, Object? value) => switch (value) {
  final bool flag => flag,
  final num number => number.toString(),
  final String text when text.isNotEmpty || key == XraySettingKeys.flow => text,
  _ => null,
};

Map<String, Object?> _setSettingsOf(Map<String, Object?> settings) =>
    <String, Object?>{
      for (final key in _xraySetKeys)
        if (_setValue(key, settings[key]) case final Object value) key: value,
    };

@immutable
final class SavedXraySet {
  const SavedXraySet({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.settings,
  });

  /// Keeps only what [_xraySetKeys] names, so a set never carries the port or
  /// a key of the server it was taken from.
  factory SavedXraySet.of({
    required String name,
    required Map<String, Object?> settings,
    required DateTime createdAt,
  }) => SavedXraySet(
    id: newUuid(),
    name: name,
    createdAt: createdAt,
    settings: _setSettingsOf(settings),
  );

  final String id;
  final String name;
  final DateTime createdAt;

  /// Flat, under this app's keys, nested only in [toJson].
  final Map<String, Object?> settings;

  Map<String, Object?> toJson() => <String, Object?>{
    _FileKeys.id: id,
    _FileKeys.name: name,
    _FileKeys.createdAt: createdAt.toUtc().toIso8601String(),
    _FileKeys.serverConfig: _nested(settings),
  };

  static SavedXraySet? fromJson(Map<String, Object?> json) {
    final settings = _flat(readObject(json, _FileKeys.serverConfig));
    if (settings.isEmpty) return null;
    return SavedXraySet(
      id: readString(json, _FileKeys.id) ?? newUuid(),
      name: readString(json, _FileKeys.name) ?? xraySetDefaultName(settings),
      createdAt:
          DateTime.tryParse(readString(json, _FileKeys.createdAt) ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      settings: settings,
    );
  }

  static Map<String, Object?> _nested(Map<String, Object?> settings) {
    Map<String, Object?> part(List<String> keys) => <String, Object?>{
      for (final key in keys)
        if (settings.containsKey(key)) key: settings[key],
    };
    final xhttp = <String, Object?>{
      ...part(_xhttpKeys),
      if (part(XraySettingKeys.xmuxKeys) case final xmux when xmux.isNotEmpty)
        _FileKeys.xmux: xmux,
      if (part(XraySettingKeys.xPaddingKeys) case final padding
          when padding.isNotEmpty)
        _FileKeys.xPadding: padding,
    };
    final mkcp = part(_mkcpKeys);
    return <String, Object?>{
      ...part(_topKeys),
      _FileKeys.settingsVersion: _settingsVersion,
      if (xhttp.isNotEmpty) _FileKeys.xhttp: xhttp,
      if (mkcp.isNotEmpty) _FileKeys.mkcp: mkcp,
    };
  }

  /// Reads the original's nesting and this app's flat keys alike.
  static Map<String, Object?> _flat(Map<String, Object?> config) {
    final xhttp = readObject(config, _FileKeys.xhttp);
    return _setSettingsOf(<String, Object?>{
      ...config,
      ...xhttp,
      ...readObject(xhttp, _FileKeys.xmux),
      ...readObject(xhttp, _FileKeys.xPadding),
      ...readObject(config, _FileKeys.mkcp),
    });
  }
}

/// A container's XRay object as the original reads it: the knobs a set carries
/// nested under `xhttp` and `mkcp`, everything else where it was.
Map<String, Object?> xrayInOriginalNesting(Map<String, Object?> protocol) =>
    <String, Object?>{
      for (final entry in protocol.entries)
        if (!_xraySetKeys.contains(entry.key)) entry.key: entry.value,
      ...SavedXraySet._nested(protocol),
    };

/// The original's own naming, «XHTTP TLS» or «RAW (TCP) Reality».
String xraySetDefaultName(Map<String, Object?> settings) {
  final transport = switch (xrayTransportOf(settings)) {
    'xhttp' => 'XHTTP',
    'mkcp' => 'mKCP',
    _ => 'RAW (TCP)',
  };
  final security = switch (xraySetting(settings, XraySettingKeys.security)) {
    'tls' => 'TLS',
    'reality' => 'Reality',
    _ => 'None',
  };
  return '$transport $security';
}

/// One knob a set would change, with values as the form shows them.
typedef XraySetChange = ({String key, String from, String to});

/// Over every key a set carries, since a key the set lacks returns to its
/// default when the set is applied.
List<XraySetChange> xraySetChanges(
  Map<String, Object?> current,
  SavedXraySet set,
) => [
  for (final key in _xraySetKeys)
    if ((_shown(current, key), _shown(set.settings, key))
        case (final from, final to) when from != to)
      (key: key, from: from, to: to),
];

/// Every switch a set carries is on by default.
String _shown(Map<String, Object?> settings, String key) => switch (key) {
  XraySettingKeys.flow => xrayFlowSetting(settings),
  _ when XrayDefaults.flagsOnByDefault.contains(key) =>
    '${xrayFlag(settings, key)}',
  _ => xraySetting(settings, key),
};

/// [current] with every knob of a set taken from [set]: the port, the key
/// switches and whatever the set does not name are left as they are.
Map<String, Object?> withXraySet(
  Map<String, Object?> current,
  SavedXraySet set,
) => <String, Object?>{
  for (final entry in current.entries)
    if (!_xraySetKeys.contains(entry.key)) entry.key: entry.value,
  ...set.settings,
};

/// Fields of an imported file that a set does not carry are named back, so the
/// screen can say what was left out.
typedef ImportedXraySet = ({SavedXraySet set, List<String> leftOut});

bool isXraySetFile(Map<String, Object?> json) =>
    json[_FileKeys.serverConfig] is Map<String, Object?>;

Result<ImportedXraySet> decodeXraySetFile(String text) {
  final decoded = decodeJsonObject(text);
  if (decoded == null) {
    return const Result.failure(ConfigFailure(ConfigFailureReason.malformed));
  }
  final set = SavedXraySet.fromJson(decoded);
  if (set == null) {
    return const Result.failure(ConfigFailure(ConfigFailureReason.malformed));
  }
  final config = readObject(decoded, _FileKeys.serverConfig);
  final xhttp = readObject(config, _FileKeys.xhttp);
  const structural = {
    _FileKeys.settingsVersion,
    _FileKeys.xhttp,
    _FileKeys.mkcp,
    _FileKeys.xmux,
    _FileKeys.xPadding,
  };
  final named = <String>{
    ...config.keys,
    ...xhttp.keys,
    ...readObject(xhttp, _FileKeys.xmux).keys,
    ...readObject(xhttp, _FileKeys.xPadding).keys,
    ...readObject(config, _FileKeys.mkcp).keys,
  };
  return Result.success((
    set: set,
    leftOut: [
      for (final key in named)
        if (!structural.contains(key) && !set.settings.containsKey(key)) key,
    ]..sort(),
  ));
}

String encodeXraySetFile(SavedXraySet set) =>
    const JsonEncoder.withIndent('  ').convert(set.toJson());

/// Newest first. A set saved under an id already here replaces it.
@immutable
final class SavedXraySets {
  const SavedXraySets(this.sets);

  static const SavedXraySets empty = SavedXraySets(<SavedXraySet>[]);

  final List<SavedXraySet> sets;

  bool get isEmpty => sets.isEmpty;

  SavedXraySets saved(SavedXraySet set) => SavedXraySets(<SavedXraySet>[
    set,
    for (final entry in sets)
      if (entry.id != set.id) entry,
  ]);

  SavedXraySets removed(String id) => SavedXraySets(<SavedXraySet>[
    for (final entry in sets)
      if (entry.id != id) entry,
  ]);

  List<Object?> toJson() => [for (final entry in sets) entry.toJson()];

  static SavedXraySets fromJson(Object? stored) {
    if (stored is! List) return empty;
    return SavedXraySets(<SavedXraySet>[
      for (final entry in stored)
        if (entry is Map<String, Object?>)
          if (SavedXraySet.fromJson(entry) case final SavedXraySet set) set,
    ]);
  }

  /// What a backup holds of them.
  static int countIn(Map<String, Object?> entries) =>
      fromJson(entries[savedXraySetsKey]).sets.length;

  /// Sets of ours win over the file's under the same id.
  static Map<String, Object?> merged(
    Map<String, Object?> here,
    Map<String, Object?> incoming,
  ) {
    return <String, Object?>{
      savedXraySetsKey: SavedXraySets(
        mergedByKey(
          fromJson(here[savedXraySetsKey]).sets,
          fromJson(incoming[savedXraySetsKey]).sets,
          (set) => set.id,
        ),
      ).toJson(),
    };
  }

  static bool ownsKey(String key) => key == savedXraySetsKey;
}

final class SavedXraySetsRepository {
  const SavedXraySetsRepository(this._store);

  final SecureStore _store;

  Future<Result<SavedXraySets>> load() async {
    switch (await _store.load()) {
      case Success(:final value):
        return Result.success(SavedXraySets.fromJson(value[savedXraySetsKey]));
      case Failure(:final failure):
        return Result.failure(failure);
    }
  }

  Future<Result<void>> save(SavedXraySets sets) =>
      _store.save(<String, Object?>{savedXraySetsKey: sets.toJson()});
}
