import 'package:meta/meta.dart';

import '../../core/text/punycode.dart';
import '../../core/text/transliteration.dart';

/// `.internal` is reserved by ICANN for private use, `.local` is mDNS and would
/// collide with the physical network.
const String deviceZone = 'internal';

enum DeviceNameIssue {
  unnameable,

  /// Neither gets the name, or it would answer for whichever was written last.
  ambiguous,
}

sealed class DeviceNaming {
  const DeviceNaming();
}

final class NamedDevice extends DeviceNaming {
  const NamedDevice(this.name, {this.alias});

  /// ASCII, `<label>.internal`. [displayDeviceName] is what a screen shows.
  final String name;

  /// A latin transliteration the resolver also answers for, null when the name is
  /// latin already, cannot be transliterated, or is held by another access.
  final String? alias;
}

final class UnnamedDevice extends DeviceNaming {
  const UnnamedDevice(this.issue);

  final DeviceNameIssue issue;
}

typedef DeviceNameSource = ({String accessName, String? deviceName});

/// Typed outranks reduced, which outranks transliterated. A collision within a
/// rank leaves everyone in it without the name.
const int _chosen = 0;
const int _reduced = 1;
const int _transliterated = 2;

/// Unique per server: the resolver and its zone are one.
@immutable
final class DeviceNames {
  const DeviceNames._(this._named, this._claims);

  static const DeviceNames empty = DeviceNames._({}, {});

  /// Keyed by client id.
  factory DeviceNames.of(Map<String, DeviceNameSource> accesses) {
    final claims = <String, ({String label, int rank})>{};
    final latin = <String, String>{};

    for (final entry in accesses.entries) {
      final chosen = entry.value.deviceName?.trim() ?? '';
      final source = chosen.isEmpty ? entry.value.accessName : chosen;
      if (deviceLabel(source) case final String label) {
        claims[entry.key] = (
          label: label,
          rank: chosen.isEmpty ? _reduced : _chosen,
        );
      }
      if (_deviceAlias(source) case final String alias) {
        latin[entry.key] = alias;
      }
    }

    final rank = <String, int>{};
    final holders = <String, int>{};
    void offer(String label, int at) {
      final held = rank[label];
      if (held == null || at < held) {
        rank[label] = at;
        holders[label] = 1;
      } else if (at == held) {
        holders[label] = (holders[label] ?? 0) + 1;
      }
    }

    for (final claim in claims.values) {
      offer(claim.label, claim.rank);
    }
    for (final alias in latin.values) {
      offer(alias, _transliterated);
    }

    bool granted(String label, int at) =>
        rank[label] == at && holders[label] == 1;

    String? aliasOf(String clientId) {
      final alias = latin[clientId];
      return alias != null && granted(alias, _transliterated)
          ? _under(alias)
          : null;
    }

    return DeviceNames._({
      for (final entry in claims.entries)
        if (granted(entry.value.label, entry.value.rank))
          entry.key: NamedDevice(
            _under(entry.value.label),
            alias: aliasOf(entry.key),
          ),
    }, claims);
  }

  final Map<String, NamedDevice> _named;
  final Map<String, ({String label, int rank})> _claims;

  DeviceNaming operator [](String clientId) =>
      _named[clientId] ??
      (_claims.containsKey(clientId)
          ? const UnnamedDevice(DeviceNameIssue.ambiguous)
          : const UnnamedDevice(DeviceNameIssue.unnameable));

  /// A non-latin name answers to two.
  Map<String, List<String>> get named => {
    for (final entry in _named.entries)
      entry.key: [
        entry.value.name,
        if (entry.value.alias case final String alias) alias,
      ],
  };

  /// Whether another access answers to [candidate] from a rank this one does not
  /// outrank. [chosen] marks the typed tunnel name, which outranks a reduced one.
  bool isTaken(
    String candidate, {
    required String clientId,
    bool chosen = false,
  }) {
    final label = deviceLabel(candidate);
    if (label == null) return false;
    final at = chosen ? _chosen : _reduced;
    return _claims.entries.any(
      (entry) =>
          entry.key != clientId &&
          entry.value.label == label &&
          entry.value.rank <= at,
    );
  }
}

String _under(String label) => '$label.$deviceZone';

final RegExp _keptRunes = RegExp(r'[\p{L}\p{N}]', unicode: true);
final RegExp _hyphenRuns = RegExp('-+');
final RegExp _edgeHyphens = RegExp(r'^-|-$');
final RegExp _hostLabel = RegExp(r'^[a-z0-9-]+$');

/// Null when nothing usable is left. Punycode, since only ASCII travels the
/// wire.
String? deviceLabel(String accessName) {
  final slug = _slugOf(accessName);
  return slug == null ? null : toAsciiDomain(slug);
}

/// Null for a name that is latin already or in a script with no table.
String? _deviceAlias(String accessName) {
  final slug = _slugOf(accessName);
  if (slug == null) return null;
  final latin = transliterateCyrillic(slug)
      .replaceAll(_hyphenRuns, '-')
      .replaceAll(_edgeHyphens, '');
  if (latin.isEmpty || latin == slug || !_hostLabel.hasMatch(latin)) {
    return null;
  }
  return toAsciiDomain(latin);
}

String? _slugOf(String accessName) {
  final buffer = StringBuffer();
  for (final rune in accessName.toLowerCase().runes) {
    final character = String.fromCharCode(rune);
    buffer.write(_keptRunes.hasMatch(character) ? character : '-');
  }
  final slug = buffer
      .toString()
      .replaceAll(_hyphenRuns, '-')
      .replaceAll(_edgeHyphens, '');
  return slug.isEmpty ? null : slug;
}

String displayDeviceName(String name) => toUnicodeDomain(name);

/// Null when the name reduces to nothing usable.
String? derivedDeviceName(String accessName) =>
    switch (deviceLabel(accessName)) {
      final String label => displayDeviceName('$label.$deviceZone'),
      _ => null,
    };

String withoutDeviceZone(String value) {
  const String suffix = '.$deviceZone';
  return value.toLowerCase().endsWith(suffix)
      ? value.substring(0, value.length - suffix.length)
      : value;
}
