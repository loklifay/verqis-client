import 'package:meta/meta.dart';

import '../../core/result.dart';
import '../storage/secure_store.dart';
import 'awg_autotune.dart';
import 'awg_generator.dart';
import 'json_read.dart';

abstract final class _TuningJournalKeys {
  static const String runs = 'Awg/tuningRuns';
}

/// Structured, so a row survives a language change. The set itself is not
/// kept, [SavedAwgSets] holds sets worth returning to.
@immutable
final class TuningEntry {
  const TuningEntry({
    required this.kind,
    required this.rose,
    required this.held,
    required this.overheadPerPacket,
    required this.overheadPerHandshake,
    this.preset,
    this.detail,
    this.rise,
    this.speed,
    this.winner = false,
  });

  final CandidateKind kind;
  final AwgPreset? preset;
  final String? detail;

  final bool rose;
  final Duration? rise;
  final bool held;

  /// Mbit/s. Null where it was never measured.
  final double? speed;

  final int overheadPerPacket;
  final int overheadPerHandshake;

  final bool winner;

  Map<String, Object?> toJson() => <String, Object?>{
    'kind': kind.name,
    'preset': ?preset?.wireName,
    if (detail != null) 'detail': detail,
    'rose': rose,
    'riseMs': ?rise?.inMilliseconds,
    'held': held,
    if (speed != null) 'speed': speed,
    'perPacket': overheadPerPacket,
    'perHandshake': overheadPerHandshake,
    if (winner) 'winner': true,
  };

  static TuningEntry? fromJson(Map<String, Object?> json) {
    final kind = readString(json, 'kind');
    if (kind == null) return null;
    final named = CandidateKind.values.where((value) => value.name == kind);
    if (named.isEmpty) return null;

    final preset = readString(json, 'preset');
    final rise = readInt(json, 'riseMs');
    final speed = json['speed'];
    return TuningEntry(
      kind: named.first,
      preset: preset == null ? null : AwgPreset.fromWireName(preset),
      detail: readString(json, 'detail'),
      rose: readBool(json, 'rose') ?? false,
      rise: rise == null ? null : Duration(milliseconds: rise),
      held: readBool(json, 'held') ?? false,
      speed: speed is num ? speed.toDouble() : null,
      overheadPerPacket: readInt(json, 'perPacket') ?? 0,
      overheadPerHandshake: readInt(json, 'perHandshake') ?? 0,
      winner: readBool(json, 'winner') ?? false,
    );
  }
}

/// The network is kept because a set measured on an unfiltered channel is the
/// fastest one, not the least visible.
@immutable
final class TuningRun {
  const TuningRun({
    required this.at,
    required this.entries,
    this.networkStamp,
    this.networkName,
    this.refusal,
  });

  final DateTime at;
  final List<TuningEntry> entries;

  /// Null where the platform would not say.
  final String? networkStamp;

  final String? networkName;

  /// Null when the run applied a winner.
  final TuningRefusal? refusal;

  bool get applied => refusal == null;

  Map<String, Object?> toJson() => <String, Object?>{
    'at': at.toIso8601String(),
    if (networkStamp != null) 'network': networkStamp,
    if (networkName != null) 'networkName': networkName,
    'refusal': ?refusal?.name,
    'entries': [for (final entry in entries) entry.toJson()],
  };

  static TuningRun? fromJson(Map<String, Object?> json) {
    final at = DateTime.tryParse(readString(json, 'at') ?? '');
    if (at == null) return null;
    final refusal = readString(json, 'refusal');
    final named = TuningRefusal.values.where((value) => value.name == refusal);

    return TuningRun(
      at: at,
      networkStamp: readString(json, 'network'),
      networkName: readString(json, 'networkName'),
      refusal: named.isEmpty ? null : named.first,
      entries: <TuningEntry>[
        for (final entry in readObjectList(json, 'entries'))
          if (TuningEntry.fromJson(entry) case final TuningEntry parsed) parsed,
      ],
    );
  }
}

@immutable
final class TuningJournal {
  const TuningJournal(this._byContainer);

  static const TuningJournal empty = TuningJournal(<String, List<TuningRun>>{});

  static const int keptRuns = 5;

  final Map<String, List<TuningRun>> _byContainer;

  /// Newest first.
  List<TuningRun> of(String serverId, String containerName) =>
      _byContainer[_key(serverId, containerName)] ?? const <TuningRun>[];

  bool get isEmpty => _byContainer.isEmpty;

  TuningJournal recorded(String serverId, String containerName, TuningRun run) {
    final key = _key(serverId, containerName);
    return TuningJournal(<String, List<TuningRun>>{
      ..._byContainer,
      key: <TuningRun>[
        run,
        ...of(serverId, containerName),
      ].take(keptRuns).toList(),
    });
  }

  TuningJournal cleared(String serverId, String containerName) {
    final key = _key(serverId, containerName);
    return TuningJournal(<String, List<TuningRun>>{
      for (final entry in _byContainer.entries)
        if (entry.key != key) entry.key: entry.value,
    });
  }

  Map<String, Object?> toJson() => <String, Object?>{
    for (final entry in _byContainer.entries)
      entry.key: [for (final run in entry.value) run.toJson()],
  };

  static TuningJournal fromJson(Object? stored) {
    if (stored is! Map<String, Object?>) return empty;
    return TuningJournal(<String, List<TuningRun>>{
      for (final entry in stored.entries)
        if (entry.value case final List<Object?> runs)
          entry.key: <TuningRun>[
            for (final run in runs)
              if (run is Map<String, Object?>)
                if (TuningRun.fromJson(run) case final TuningRun parsed) parsed,
          ],
    });
  }

  static String _key(String serverId, String containerName) =>
      '$serverId/$containerName';
}

final class TuningJournalRepository {
  const TuningJournalRepository(this._store);

  final SecureStore _store;

  Future<Result<TuningJournal>> load() async {
    switch (await _store.load()) {
      case Success(:final value):
        return Result.success(
          TuningJournal.fromJson(value[_TuningJournalKeys.runs]),
        );
      case Failure(:final failure):
        return Result.failure(failure);
    }
  }

  Future<Result<void>> save(TuningJournal journal) =>
      _store.save(<String, Object?>{_TuningJournalKeys.runs: journal.toJson()});
}
