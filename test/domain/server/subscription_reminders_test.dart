import 'package:verqis_client/domain/server/server_catalog.dart';
import 'package:verqis_client/domain/server/subscription.dart';
import 'package:verqis_client/domain/server/subscription_reminders.dart';
import 'package:flutter_test/flutter_test.dart';

final DateTime _expire = DateTime.utc(2026, 12, 20, 12);

ServerGroup _subscription({DateTime? expire}) => ServerGroup(
  id: 'g1',
  name: 'Provider',
  source: SubscriptionSource(
    url: 'https://panel.example/s',
    arrival: SubscriptionArrival(
      usage: SubscriptionUsage(expire: expire ?? _expire),
    ),
  ),
);

List<ReminderStage> _stagesAt(DateTime now, {DateTime? expire}) => [
  for (final reminder in remindersAt([_subscription(expire: expire)], now))
    reminder.stage,
];

void main() {
  group('subscription reminders', () {
    test('are all still to come a fortnight ahead', () {
      expect(_stagesAt(_expire.subtract(const Duration(days: 14))), [
        ReminderStage.week,
        ReminderStage.threeDays,
        ReminderStage.day,
        ReminderStage.ended,
      ]);
    });

    test('keep only the latest of those already due', () {
      final now = _expire.subtract(const Duration(days: 2));

      expect(_stagesAt(now), [
        ReminderStage.day,
        ReminderStage.ended,
        ReminderStage.threeDays,
      ]);
    });

    test('tell about the end for a day, then stop', () {
      expect(_stagesAt(_expire.add(const Duration(hours: 23))), [
        ReminderStage.ended,
      ]);
      expect(_stagesAt(_expire.add(endedReminderWindow)), isEmpty);
    });

    test('come again for a renewed subscription', () {
      final now = _expire.subtract(const Duration(days: 14));
      final renewed = _expire.add(const Duration(days: 30));
      final before = remindersAt([_subscription()], now).first;
      final after = remindersAt([_subscription(expire: renewed)], now).first;

      expect(before.stage, after.stage);
      expect(before.key, isNot(after.key));
    });

    test('pass over a group without an end', () {
      expect(
        remindersAt([const ServerGroup(id: 'g2', name: 'Own')], _expire),
        isEmpty,
      );
    });
  });
}
