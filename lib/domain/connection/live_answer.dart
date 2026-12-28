import 'package:meta/meta.dart';

/// Why a config waits for a reconnect, as both platforms name it.
enum LiveWait {
  rulesSwitch('rules_switch'),
  appMode('app_mode'),
  nameRefusal('name_refusal'),
  resolver('resolver'),
  localNetwork('local_network'),
  dns('dns'),
  ipv6('ipv6'),
  engine('engine'),
  server('server'),
  other('other');

  const LiveWait(this.wireName);

  final String wireName;

  static LiveWait? fromWireName(String? name) {
    for (final wait in values) {
      if (wait.wireName == name) return wait;
    }
    return null;
  }
}

/// What a live session made of a config it was given.
@immutable
final class LiveAnswer {
  const LiveAnswer({
    required this.applied,
    this.flowsDropped = false,
    this.waitsFor,
  });

  static const LiveAnswer unknown = LiveAnswer(applied: false);
  static const LiveAnswer taken = LiveAnswer(applied: true);

  final bool applied;

  /// Taken by raising the way out anew: the connections open before it
  /// reopened under the new config.
  final bool flowsDropped;

  /// Why a config not applied waits, null when the platform did not say.
  final LiveWait? waitsFor;

  @override
  bool operator ==(Object other) =>
      other is LiveAnswer &&
      other.applied == applied &&
      other.flowsDropped == flowsDropped &&
      other.waitsFor == waitsFor;

  @override
  int get hashCode => Object.hash(applied, flowsDropped, waitsFor);
}

/// A platform's answer: a reason this client has no word for yet is still a
/// reason.
LiveAnswer liveAnswerOf({
  required bool applied,
  required bool flowsDropped,
  required String? waitsFor,
}) => LiveAnswer(
  applied: applied,
  flowsDropped: applied && flowsDropped,
  waitsFor: applied || waitsFor == null
      ? null
      : LiveWait.fromWireName(waitsFor) ?? LiveWait.other,
);
