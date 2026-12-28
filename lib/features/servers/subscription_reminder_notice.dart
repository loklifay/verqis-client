import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../domain/server/subscription_reminders.dart';
import '../../l10n/app_localizations.dart';
import 'subscription_reminder_providers.dart';

/// Words the reminders the window shows itself.
class SubscriptionReminderNotice extends ConsumerStatefulWidget {
  const SubscriptionReminderNotice({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<SubscriptionReminderNotice> createState() =>
      _SubscriptionReminderNoticeState();
}

class _SubscriptionReminderNoticeState
    extends ConsumerState<SubscriptionReminderNotice> {
  final Set<String> _announcing = {};

  @override
  void initState() {
    super.initState();
    ref.listenManual(
      subscriptionRemindersProvider,
      // After the frame: the first call comes from here, before any context.
      (_, due) => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) due.forEach(_announce);
      }),
      fireImmediately: true,
    );
  }

  void _announce(SubscriptionReminder reminder) {
    if (!_announcing.add(reminder.key)) return;
    final l10n = AppLocalizations.of(context);
    final date = DateFormat.yMMMd(Localizations.localeOf(context).toString())
        .format(reminder.expire.toLocal());
    unawaited(
      ref
          .read(subscriptionRemindersProvider.notifier)
          .announce(
            reminder,
            title: l10n.appTitle,
            text: reminder.ended
                ? l10n.subscriptionExpiredNotice(reminder.name, date)
                : l10n.subscriptionExpiresSoon(reminder.name, date),
          ),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
