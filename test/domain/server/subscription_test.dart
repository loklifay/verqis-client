import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/domain/server/subscription.dart';
import 'package:flutter_test/flutter_test.dart';

Duration _ms(int milliseconds) => Duration(milliseconds: milliseconds);

void main() {
  group('the fastest server', () {
    test('is the one with the shortest answer', () {
      expect(fastestServer({'a': _ms(80), 'b': _ms(20), 'c': _ms(45)}), 'b');
    });

    test('is none where nothing answered', () {
      expect(fastestServer(const {}, current: 'a'), isNull);
    });

    test('gives way to the current one within a fifth', () {
      final answered = {'a': _ms(115), 'b': _ms(100)};

      expect(fastestServer(answered, current: 'a'), 'a');
      expect(fastestServer({...answered, 'a': _ms(125)}, current: 'a'), 'b');
    });

    test('gives way within ten milliseconds where a fifth is less', () {
      final answered = {'a': _ms(19), 'b': _ms(10)};

      expect(fastestServer(answered, current: 'a'), 'a');
      expect(fastestServer({...answered, 'a': _ms(21)}, current: 'a'), 'b');
    });

    test('a current one that did not answer is not kept', () {
      expect(fastestServer({'b': _ms(300)}, current: 'a'), 'b');
    });
  });

  group('the backup link', () {
    test('given here is stronger than the provider\'s', () {
      const source = SubscriptionSource(
        url: 'https://panel.example/s',
        fallbackUrl: 'https://mine.example/s',
        arrival: SubscriptionArrival(fallbackUrl: 'https://backup.example/s'),
      );

      expect(source.fallback, 'https://mine.example/s');
      expect(
        source.copyWith(clearFallbackUrl: true).fallback,
        'https://backup.example/s',
      );
    });

    test('is none where the provider names the link itself', () {
      const source = SubscriptionSource(
        url: 'https://panel.example/s',
        arrival: SubscriptionArrival(fallbackUrl: 'https://panel.example/s'),
      );

      expect(source.fallback, isNull);
    });
  });

  group('the origin of a setting', () {
    test('is the application where the provider said nothing', () {
      const source = SubscriptionSource(url: 'https://panel.example/s');

      expect(source.titleOrigin, SettingOrigin.application);
      expect(source.intervalOrigin, SettingOrigin.application);
      expect(source.userAgentOrigin, SettingOrigin.application);
    });

    test('is the provider where it said and nothing was chosen here', () {
      const source = SubscriptionSource(
        url: 'https://panel.example/s',
        arrival: SubscriptionArrival(title: 'Provider', providerHours: 6),
      );

      expect(source.titleOrigin, SettingOrigin.provider);
      expect(source.intervalOrigin, SettingOrigin.provider);
    });

    test('is here over the provider', () {
      const source = SubscriptionSource(
        url: 'https://panel.example/s',
        interval: SubscriptionInterval.manual,
        followsTitle: false,
        userAgent: 'Happ/3.0.0',
        arrival: SubscriptionArrival(title: 'Provider', providerHours: 6),
      );

      expect(source.titleOrigin, SettingOrigin.here);
      expect(source.intervalOrigin, SettingOrigin.here);
      expect(source.userAgentOrigin, SettingOrigin.here);
    });
  });

  group('failing updates', () {
    final since = DateTime.utc(2026, 11, 1);
    const failure = SubscriptionFailure(SubscriptionFailureReason.unreachable);
    final source = SubscriptionSource(
      url: 'https://panel.example/s',
      arrival: SubscriptionArrival(updatedAt: DateTime.utc(2026, 10, 30)),
    ).failedAt(failure, since);

    test('keep the time of the first failure in a row', () {
      final again = source.failedAt(
        failure,
        since.add(const Duration(days: 1)),
      );

      expect(again.failingSince, since);
      expect(again.copyWith(clearFailure: true).failingSince, isNull);
    });

    test('wait for the provider\'s retry-after', () {
      final askAfter = since.add(const Duration(hours: 2));
      final held = source.failedAt(
        SubscriptionFailure(
          SubscriptionFailureReason.refused,
          askAfter: askAfter,
        ),
        since,
      );

      expect(held.heldOffAt(since.add(const Duration(hours: 1))), isTrue);
      expect(held.dueAt(since.add(const Duration(hours: 1))), isFalse);
      expect(held.heldOffAt(askAfter), isFalse);
      expect(held.dueAt(askAfter), isTrue);
    });

    test('stop the subscription being fetched on its own after three days', () {
      final before = since.add(const Duration(days: 2, hours: 23));
      final after = since.add(const Duration(days: 3));

      expect(source.dueAt(before), isTrue);
      expect(source.pausedAt(after), isTrue);
      expect(source.dueAt(after), isFalse);
      expect(source.inactiveAt(after), (
        reason: InactiveReason.failing,
        since: since,
      ));
      expect(source.inactiveAt(before), isNull);
    });
  });

  group('an inactive subscription', () {
    test('is one whose expiry has passed', () {
      final expire = DateTime.utc(2026, 11, 1);
      final source = SubscriptionSource(
        url: 'https://panel.example/s',
        arrival: SubscriptionArrival(usage: SubscriptionUsage(expire: expire)),
      );

      expect(
        source.inactiveAt(expire.subtract(const Duration(minutes: 1))),
        isNull,
      );
      expect(source.inactiveAt(expire), (
        reason: InactiveReason.expired,
        since: expire,
      ));
    });

    test('is not one out of traffic', () {
      const source = SubscriptionSource(
        url: 'https://panel.example/s',
        arrival: SubscriptionArrival(
          usage: SubscriptionUsage(upload: 5, download: 5, total: 10),
        ),
      );

      expect(source.inactiveAt(DateTime.utc(2026, 11, 15)), isNull);
    });
  });
}
