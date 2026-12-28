import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/desktop/desktop_providers.dart';
import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../data/platform/platform_providers.dart';
import '../../data/settings/preference_keys.dart';
import '../../app/theme/theme_providers.dart';
import '../../data/settings/preference_writes.dart';
import '../../domain/server/subscription_reminders.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/private_text.dart';
import '../settings/privacy_providers.dart';
import '../settings/settings_providers.dart';
import 'servers_providers.dart';

part 'subscription_reminder_providers.g.dart';

const AppLogger _logger = AppLogger('subscription');

/// What was shown, which is state and not a setting.
const Set<String> subscriptionReminderPreferenceKeys = <String>{
  subscriptionRemindersShownKey,
};

/// A clock moved or a machine asleep past the next reminder is caught by then.
const Duration subscriptionReminderLongestWait = Duration(hours: 1);

/// Null where nothing waits, so a widget test holds no timer.
@Riverpod(keepAlive: true)
Duration? subscriptionReminderWait(Ref ref) => null;

/// The reminders due and not yet shown by the window. Android's alarm shows
/// them itself, with the application closed too, so there it holds only those
/// no notification was allowed for.
@Riverpod(keepAlive: true)
class SubscriptionReminders extends _$SubscriptionReminders {
  Timer? _next;

  /// The last list the platform answered for, and its answer.
  List<SubscriptionReminder>? _handed;
  bool _platformShows = false;
  int _asked = 0;

  /// Keys the platform left to the window. It names each once, so they stay
  /// until shown.
  final Set<String> _missed = {};

  @override
  List<SubscriptionReminder> build() {
    ref.onDispose(() => _next?.cancel());
    final lifecycle = AppLifecycleListener(onShow: _askAgain);
    ref.onDispose(lifecycle.dispose);
    final enabled = ref.watch(subscriptionRemindersControllerProvider);
    final hidesNames = ref.watch(
      privacyHidesProvider(PrivacyCategory.subscriptionNames),
    );
    final groups = ref.watch(
      serversControllerProvider.select((state) => state.value?.catalog.groups),
    );
    final reminders = !enabled || groups == null
        ? const <SubscriptionReminder>[]
        : [
            for (final reminder in remindersAt(groups, DateTime.now()))
              hidesNames ? _nameless(reminder) : reminder,
          ];
    if (groups == null) return const [];
    if (listEquals(reminders, _handed)) {
      return _dueOf(reminders);
    }
    // Nothing is due before the platform says who shows it.
    unawaited(_hand(reminders));
    return const [];
  }

  /// Shown on the desktop: no reminder with this key comes again.
  Future<void> announce(
    SubscriptionReminder reminder, {
    required String title,
    required String text,
  }) async {
    final notified = await ref
        .read(desktopTrayProvider)
        .notify(title: title, text: text);
    _missed.remove(reminder.key);
    if (!notified) ref.read(toastQueueProvider.notifier).info(text);
    final preferences = ref.read(sharedPreferencesProvider);
    final current = {
      for (final handed in _handed ?? const <SubscriptionReminder>[])
        handed.key,
    };
    final shown = {
      ...?preferences.getStringList(subscriptionRemindersShownKey),
      reminder.key,
    }.where(current.contains).toList();
    await preferences.persistStringList(subscriptionRemindersShownKey, shown);
    state = [
      for (final waiting in state)
        if (waiting.key != reminder.key) waiting,
    ];
  }

  /// An alarm may have come due while nobody could be notified.
  void _askAgain() {
    if (!_platformShows) return;
    _handed = null;
    ref.invalidateSelf();
  }

  /// A platform that failed leaves them to the window.
  Future<void> _hand(List<SubscriptionReminder> reminders) async {
    final asked = ++_asked;
    List<String>? missed;
    try {
      missed = await ref
          .read(systemChannelProvider)
          .setSubscriptionReminders(reminders);
    } on AppFailure catch (failure) {
      _logger.failure('The platform did not take the reminders', failure);
    }
    if (!ref.mounted) return;
    _missed.addAll(missed ?? const []);
    if (asked != _asked) return;
    final shows = missed != null;
    _handed = reminders;
    _platformShows = shows;
    _next?.cancel();
    state = _dueOf(reminders);
    if (!shows) _wakeFor(reminders);
  }

  List<SubscriptionReminder> _dueOf(List<SubscriptionReminder> reminders) {
    if (_platformShows) {
      return [
        for (final reminder in reminders)
          if (_missed.contains(reminder.key)) reminder,
      ];
    }
    final now = DateTime.now();
    final shown = {
      ...?ref
          .read(sharedPreferencesProvider)
          .getStringList(subscriptionRemindersShownKey),
    };
    return [
      for (final reminder in reminders)
        if (!reminder.at.isAfter(now) && !shown.contains(reminder.key))
          reminder,
    ];
  }

  void _wakeFor(List<SubscriptionReminder> reminders) {
    final now = DateTime.now();
    final ahead = [
      for (final reminder in reminders)
        if (reminder.at.isAfter(now)) reminder.at.difference(now),
    ];
    final longest = ref.read(subscriptionReminderWaitProvider);
    if (ahead.isEmpty || longest == null) return;
    final soonest = ahead.reduce((a, b) => a < b ? a : b);
    _next = Timer(soonest < longest ? soonest : longest, () {
      final handed = _handed;
      if (!ref.mounted || handed == null) return;
      state = _dueOf(handed);
      _wakeFor(handed);
    });
  }
}

SubscriptionReminder _nameless(SubscriptionReminder reminder) =>
    SubscriptionReminder(
      groupId: reminder.groupId,
      name: PrivateText.dotsFor(reminder.name),
      expire: reminder.expire,
      stage: reminder.stage,
    );
