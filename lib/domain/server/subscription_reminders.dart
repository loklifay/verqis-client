import 'package:meta/meta.dart';

import 'server_catalog.dart';

/// How long before the end a reminder comes, the last one on the day itself.
enum ReminderStage {
  week(Duration(days: 7)),
  threeDays(Duration(days: 3)),
  day(Duration(days: 1)),
  ended(Duration.zero);

  const ReminderStage(this.before);

  final Duration before;
}

/// An ended subscription is still told about for this long, not after.
const Duration endedReminderWindow = Duration(days: 1);

/// One reminder of one group's end. The end is in [key], so a renewed
/// subscription is reminded again.
@immutable
final class SubscriptionReminder {
  const SubscriptionReminder({
    required this.groupId,
    required this.name,
    required this.expire,
    required this.stage,
  });

  final String groupId;
  final String name;
  final DateTime expire;
  final ReminderStage stage;

  DateTime get at => expire.subtract(stage.before);

  bool get ended => stage == ReminderStage.ended;

  String get key =>
      '$groupId|${expire.toUtc().millisecondsSinceEpoch}|${stage.name}';

  @override
  bool operator ==(Object other) =>
      other is SubscriptionReminder &&
      other.groupId == groupId &&
      other.name == name &&
      other.expire == expire &&
      other.stage == stage;

  @override
  int get hashCode => Object.hash(groupId, name, expire, stage);
}

/// Every reminder still to come, and of those already due only the latest of
/// each group: a device asleep through two stages hears one.
List<SubscriptionReminder> remindersAt(
  Iterable<ServerGroup> groups,
  DateTime now,
) => [
  for (final group in groups)
    if (group.expiresAt case final expire?) ..._remindersOf(group, expire, now),
];

Iterable<SubscriptionReminder> _remindersOf(
  ServerGroup group,
  DateTime expire,
  DateTime now,
) sync* {
  if (!now.isBefore(expire.add(endedReminderWindow))) return;
  SubscriptionReminder? due;
  for (final stage in ReminderStage.values) {
    final reminder = SubscriptionReminder(
      groupId: group.id,
      name: group.name,
      expire: expire,
      stage: stage,
    );
    if (reminder.at.isAfter(now)) {
      yield reminder;
    } else {
      due = reminder;
    }
  }
  if (due != null) yield due;
}
