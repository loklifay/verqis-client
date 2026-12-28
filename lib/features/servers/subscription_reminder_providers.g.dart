// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'subscription_reminder_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Null where nothing waits, so a widget test holds no timer.

@ProviderFor(subscriptionReminderWait)
final subscriptionReminderWaitProvider = SubscriptionReminderWaitProvider._();

/// Null where nothing waits, so a widget test holds no timer.

final class SubscriptionReminderWaitProvider
    extends $FunctionalProvider<Duration?, Duration?, Duration?>
    with $Provider<Duration?> {
  /// Null where nothing waits, so a widget test holds no timer.
  SubscriptionReminderWaitProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'subscriptionReminderWaitProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$subscriptionReminderWaitHash();

  @$internal
  @override
  $ProviderElement<Duration?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  Duration? create(Ref ref) {
    return subscriptionReminderWait(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Duration? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Duration?>(value),
    );
  }
}

String _$subscriptionReminderWaitHash() =>
    r'71b345cc67be039dbd048606a91bc1662868f43e';

/// The reminders due and not yet shown by the window. Android's alarm shows
/// them itself, with the application closed too, so there it holds only those
/// no notification was allowed for.

@ProviderFor(SubscriptionReminders)
final subscriptionRemindersProvider = SubscriptionRemindersProvider._();

/// The reminders due and not yet shown by the window. Android's alarm shows
/// them itself, with the application closed too, so there it holds only those
/// no notification was allowed for.
final class SubscriptionRemindersProvider
    extends
        $NotifierProvider<SubscriptionReminders, List<SubscriptionReminder>> {
  /// The reminders due and not yet shown by the window. Android's alarm shows
  /// them itself, with the application closed too, so there it holds only those
  /// no notification was allowed for.
  SubscriptionRemindersProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'subscriptionRemindersProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$subscriptionRemindersHash();

  @$internal
  @override
  SubscriptionReminders create() => SubscriptionReminders();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<SubscriptionReminder> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<SubscriptionReminder>>(value),
    );
  }
}

String _$subscriptionRemindersHash() =>
    r'37356e13ee3f1046efa86dd32703daa44006b129';

/// The reminders due and not yet shown by the window. Android's alarm shows
/// them itself, with the application closed too, so there it holds only those
/// no notification was allowed for.

abstract class _$SubscriptionReminders
    extends $Notifier<List<SubscriptionReminder>> {
  List<SubscriptionReminder> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref
            as $Ref<List<SubscriptionReminder>, List<SubscriptionReminder>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<
                List<SubscriptionReminder>,
                List<SubscriptionReminder>
              >,
              List<SubscriptionReminder>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
