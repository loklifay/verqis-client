import '../../domain/traffic/dpi_strategy.dart';
import '../config/json_read.dart';

/// Shared with the router, which reads exactly this shape, change both
/// together.
abstract final class DpiKeys {
  /// In the tunnel config and in the router's policy document respectively.
  static const String bypass = 'dpiBypass';
  static const String inPolicy = 'dpi';

  /// Absent where the client keeps no learned list, which tells the router to
  /// learn none.
  static const String autoList = 'dpiAutoList';
  static const String networkRungs = 'dpiNetworkRungs';

  static const String climb = 'dpiClimb';
  static const String climbMarks = 'dpiClimbMarks';
  static const String autoName = 'name';
  static const String autoRung = 'rung';
  static const String autoPath = 'path';
  static const String autoStrategy = 'strategy';
  static const String autoSource = 'source';
  static const String autoFrozen = 'frozen';

  /// Per-service strategies a rule may name instead of the session's own.
  static const String strategies = 'dpiStrategies';
  static const String content = 'dpiContent';
  static const String contentMatch = 'match';
  static const String profile = 'profile';

  /// Read by the Android router alone.
  static const String telegramRelay = 'telegramRelay';
  static const String telegramFronting = 'telegramFronting';
  static const String telegramWorkers = 'telegramWorkers';
  static const String telegramCommunity = 'telegramCommunity';

  static const String tls = 'tls';
  static const String http = 'http';
  static const String datagram = 'datagram';

  static const String split = 'split';
  static const String records = 'records';
  static const String disorder = 'disorder';
  static const String outOfBand = 'outOfBand';
  static const String outOfBandByte = 'outOfBandByte';
  static const String outOfBandData = 'outOfBandData';
  static const String hops = 'hops';
  static const String delayMillis = 'delayMillis';
  static const String tlsMinor = 'tlsMinor';

  /// A flag on a stream, an object on a datagram.
  static const String fake = 'fake';
  static const String fakeHops = 'fakeHops';
  static const String fakeName = 'fakeName';
  static const String fakeRandomize = 'fakeRandomize';
  static const String fakeRepeats = 'fakeRepeats';
  static const String blockQuic = 'blockQuic';
  static const String maxSegment = 'maxSegment';
  static const String payload = 'payload';
  static const String length = 'length';
  static const String repeats = 'repeats';
  static const String on = 'on';
}

/// Defaults are left out, not written as zeroes.
Map<String, Object?> encodeDpiStrategy(DpiStrategy strategy) =>
    <String, Object?>{
      if (!strategy.tls.isEmpty) DpiKeys.tls: _encodeStream(strategy.tls),
      if (!strategy.http.isEmpty) DpiKeys.http: _encodeStream(strategy.http),
      if (strategy.datagram case final DpiFake fake)
        DpiKeys.datagram: <String, Object?>{DpiKeys.fake: _encodeFake(fake)},
      if (strategy.maxSegment != 0) DpiKeys.maxSegment: strategy.maxSegment,
      if (strategy.blockQuic) DpiKeys.blockQuic: true,
    };

DpiStrategy decodeDpiStrategy(Map<String, Object?> json) {
  final datagram = readObject(json, DpiKeys.datagram);
  final fake = readObject(datagram, DpiKeys.fake);
  return DpiStrategy(
    tls: _decodeStream(readObject(json, DpiKeys.tls)),
    http: _decodeStream(readObject(json, DpiKeys.http)),
    datagram: fake.isEmpty ? null : _decodeFake(fake),
    maxSegment: readInt(json, DpiKeys.maxSegment) ?? 0,
    blockQuic: readBool(json, DpiKeys.blockQuic) ?? false,
  );
}

Map<String, Object?> _encodeStream(DpiStream stream) => <String, Object?>{
  if (stream.split.isNotEmpty) DpiKeys.split: stream.split,
  if (stream.records.isNotEmpty) DpiKeys.records: stream.records,
  if (stream.disorder) DpiKeys.disorder: true,
  if (stream.outOfBand) DpiKeys.outOfBand: true,
  if (stream.outOfBandByte != 0) DpiKeys.outOfBandByte: stream.outOfBandByte,
  if (stream.outOfBandData) DpiKeys.outOfBandData: true,
  if (stream.tlsMinor != 0) DpiKeys.tlsMinor: stream.tlsMinor,
  if (stream.hops != 0) DpiKeys.hops: stream.hops,
  if (stream.fake) DpiKeys.fake: true,
  if (stream.fakeHops != 0) DpiKeys.fakeHops: stream.fakeHops,
  if (stream.fakeName.isNotEmpty) DpiKeys.fakeName: stream.fakeName,
  if (stream.fakeRandomize) DpiKeys.fakeRandomize: true,
  if (stream.fakeRepeats > 0) DpiKeys.fakeRepeats: stream.fakeRepeats,
  if (stream.delayMillis != 0) DpiKeys.delayMillis: stream.delayMillis,
};

DpiStream _decodeStream(Map<String, Object?> json) => DpiStream(
  split: readStringList(json, DpiKeys.split),
  records: readStringList(json, DpiKeys.records),
  disorder: readBool(json, DpiKeys.disorder) ?? false,
  outOfBand: readBool(json, DpiKeys.outOfBand) ?? false,
  outOfBandByte: readInt(json, DpiKeys.outOfBandByte) ?? 0,
  outOfBandData: readBool(json, DpiKeys.outOfBandData) ?? false,
  tlsMinor: readInt(json, DpiKeys.tlsMinor) ?? 0,
  hops: readInt(json, DpiKeys.hops) ?? 0,
  fake: readBool(json, DpiKeys.fake) ?? false,
  fakeHops: readInt(json, DpiKeys.fakeHops) ?? 0,
  fakeName: readString(json, DpiKeys.fakeName) ?? '',
  fakeRandomize: readBool(json, DpiKeys.fakeRandomize) ?? false,
  fakeRepeats: readInt(json, DpiKeys.fakeRepeats) ?? 0,
  delayMillis: readInt(json, DpiKeys.delayMillis) ?? 0,
);

Map<String, Object?> _encodeFake(DpiFake fake) => <String, Object?>{
  DpiKeys.payload: fake.payload,
  if (fake.length != 0) DpiKeys.length: fake.length,
  if (fake.repeats != 1) DpiKeys.repeats: fake.repeats,
  if (fake.hops != 0) DpiKeys.hops: fake.hops,
  if (fake.on != DpiFake.anyDatagram) DpiKeys.on: fake.on,
};

DpiFake _decodeFake(Map<String, Object?> json) => DpiFake(
  payload: readString(json, DpiKeys.payload) ?? DpiFake.randomPayload,
  length: readInt(json, DpiKeys.length) ?? 0,
  repeats: readInt(json, DpiKeys.repeats) ?? 1,
  hops: readInt(json, DpiKeys.hops) ?? 0,
  on: readString(json, DpiKeys.on) ?? DpiFake.anyDatagram,
);
