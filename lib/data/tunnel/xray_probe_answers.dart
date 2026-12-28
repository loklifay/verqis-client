import '../config/json_read.dart';
import 'probe_result.dart';

/// The fewest entrances any device asks together. A batch is given one probe
/// timeout per this many documents, however many the device takes.
const int _xrayProbesAtOnce = 8;

/// Batches asked together, each on a core of its own. The Android probe
/// process serves as many at once.
const int xrayProbeCallsAtOnce = 4;

/// The documents of one batch, one core: a silent entrance holds its batch for
/// the whole timeout, so a wide batch pays it once where narrow ones pay each.
const int xrayProbeBatch = 64;

/// The time a batch of [count] documents is given, each under [timeout].
Duration xrayBatchTime(int count, Duration timeout) {
  final rounds = (count + _xrayProbesAtOnce - 1) ~/ _xrayProbesAtOnce;
  return timeout * (rounds < 1 ? 1 : rounds);
}

/// The answers of the desktop service's `xray.probe` and of the Android probe
/// process, which share one shape: one per document asked, in their order.
/// A list of another length answers nothing it can be trusted for.
List<ProbeResult> xrayProbeAnswers(Object? answers, int asked) {
  final list = answers is List<Object?> ? answers : const <Object?>[];
  if (list.length != asked) {
    return List<ProbeResult>.filled(asked, const ProbeUnaskable('answer'));
  }
  return [
    for (final entry in list)
      if (entry case final Map<String, Object?> answer)
        if (readBool(answer, 'answered') ?? false)
          ProbeAnswered(
            Duration(milliseconds: readInt(answer, 'roundTrip') ?? 0),
          )
        else if (readString(answer, 'unaskable') case final String reason)
          ProbeUnaskable(reason)
        else
          ProbeSilence(readString(answer, 'silence'))
      else
        const ProbeUnaskable('answer'),
  ];
}

/// What an entrance asked past the freeze threshold said.
enum FreezeVerdict {
  /// The padded request was answered whole or past the threshold.
  held,

  /// The answer stalled or was cut inside its own framing.
  frozen,

  /// Nothing to judge by: no handshake through the entrance, a page that did
  /// not answer, a core that would not start.
  unknown,
}

/// The same answers as [xrayProbeAnswers], read for a freeze.
List<FreezeVerdict> xrayFreezeVerdicts(Object? answers, int asked) {
  final list = answers is List<Object?> ? answers : const <Object?>[];
  if (list.length != asked) {
    return List<FreezeVerdict>.filled(asked, FreezeVerdict.unknown);
  }
  return [
    for (final entry in list)
      switch (entry) {
        final Map<String, Object?> answer
            when readBool(answer, 'frozen') ?? false =>
          FreezeVerdict.frozen,
        final Map<String, Object?> answer
            when readBool(answer, 'answered') ?? false =>
          FreezeVerdict.held,
        _ => FreezeVerdict.unknown,
      },
  ];
}
