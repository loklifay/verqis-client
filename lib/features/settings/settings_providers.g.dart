// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'settings_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Null while the switch is off, whatever stamp is stored: a process can die
/// between the two writes.

@ProviderFor(loggingSince)
final loggingSinceProvider = LoggingSinceProvider._();

/// Null while the switch is off, whatever stamp is stored: a process can die
/// between the two writes.

final class LoggingSinceProvider
    extends $FunctionalProvider<DateTime?, DateTime?, DateTime?>
    with $Provider<DateTime?> {
  /// Null while the switch is off, whatever stamp is stored: a process can die
  /// between the two writes.
  LoggingSinceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'loggingSinceProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$loggingSinceHash();

  @$internal
  @override
  $ProviderElement<DateTime?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  DateTime? create(Ref ref) {
    return loggingSince(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DateTime? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DateTime?>(value),
    );
  }
}

String _$loggingSinceHash() => r'41bad2c5d949280b6a58a2965916fbc6cde00ef5';

/// Null while the log is off, unstamped, or kept with no end.

@ProviderFor(loggingUntil)
final loggingUntilProvider = LoggingUntilProvider._();

/// Null while the log is off, unstamped, or kept with no end.

final class LoggingUntilProvider
    extends $FunctionalProvider<DateTime?, DateTime?, DateTime?>
    with $Provider<DateTime?> {
  /// Null while the log is off, unstamped, or kept with no end.
  LoggingUntilProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'loggingUntilProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$loggingUntilHash();

  @$internal
  @override
  $ProviderElement<DateTime?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  DateTime? create(Ref ref) {
    return loggingUntil(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DateTime? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DateTime?>(value),
    );
  }
}

String _$loggingUntilHash() => r'769fa941459321d6a04f5f26664f20b87231b75e';

@ProviderFor(LoggingLifetimeController)
final loggingLifetimeControllerProvider = LoggingLifetimeControllerProvider._();

final class LoggingLifetimeControllerProvider
    extends $NotifierProvider<LoggingLifetimeController, LoggingLifetime> {
  LoggingLifetimeControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'loggingLifetimeControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$loggingLifetimeControllerHash();

  @$internal
  @override
  LoggingLifetimeController create() => LoggingLifetimeController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(LoggingLifetime value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<LoggingLifetime>(value),
    );
  }
}

String _$loggingLifetimeControllerHash() =>
    r'464f39e97f392b901edac7314645e25709a38044';

abstract class _$LoggingLifetimeController extends $Notifier<LoggingLifetime> {
  LoggingLifetime build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<LoggingLifetime, LoggingLifetime>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<LoggingLifetime, LoggingLifetime>,
              LoggingLifetime,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(LogSizeLimitController)
final logSizeLimitControllerProvider = LogSizeLimitControllerProvider._();

final class LogSizeLimitControllerProvider
    extends $NotifierProvider<LogSizeLimitController, LogSizeLimit> {
  LogSizeLimitControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'logSizeLimitControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$logSizeLimitControllerHash();

  @$internal
  @override
  LogSizeLimitController create() => LogSizeLimitController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(LogSizeLimit value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<LogSizeLimit>(value),
    );
  }
}

String _$logSizeLimitControllerHash() =>
    r'b684826d910238f11b7c81aea00b70ffe02c9903';

abstract class _$LogSizeLimitController extends $Notifier<LogSizeLimit> {
  LogSizeLimit build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<LogSizeLimit, LogSizeLimit>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<LogSizeLimit, LogSizeLimit>,
              LogSizeLimit,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// One switch for the app's in-memory log and the tunnel's file.

@ProviderFor(LoggingEnabledController)
final loggingEnabledControllerProvider = LoggingEnabledControllerProvider._();

/// One switch for the app's in-memory log and the tunnel's file.
final class LoggingEnabledControllerProvider
    extends $NotifierProvider<LoggingEnabledController, bool> {
  /// One switch for the app's in-memory log and the tunnel's file.
  LoggingEnabledControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'loggingEnabledControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$loggingEnabledControllerHash();

  @$internal
  @override
  LoggingEnabledController create() => LoggingEnabledController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$loggingEnabledControllerHash() =>
    r'20f44338a2d1da1167b2d52ff42b38a037aa3abb';

/// One switch for the app's in-memory log and the tunnel's file.

abstract class _$LoggingEnabledController extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Null keeps the config's own. One value for all servers: MTU is a property of
/// the path, which starts at this device.

@ProviderFor(MtuController)
final mtuControllerProvider = MtuControllerProvider._();

/// Null keeps the config's own. One value for all servers: MTU is a property of
/// the path, which starts at this device.
final class MtuControllerProvider
    extends $NotifierProvider<MtuController, int?> {
  /// Null keeps the config's own. One value for all servers: MTU is a property of
  /// the path, which starts at this device.
  MtuControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'mtuControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$mtuControllerHash();

  @$internal
  @override
  MtuController create() => MtuController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(int? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<int?>(value),
    );
  }
}

String _$mtuControllerHash() => r'2b66338411ae9a67d627d8c59fe45d8eb6e46de7';

/// Null keeps the config's own. One value for all servers: MTU is a property of
/// the path, which starts at this device.

abstract class _$MtuController extends $Notifier<int?> {
  int? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<int?, int?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<int?, int?>,
              int?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Off hides the whole feature, the stored rules stay.

@ProviderFor(DpiBypassEnabledController)
final dpiBypassEnabledControllerProvider =
    DpiBypassEnabledControllerProvider._();

/// Off hides the whole feature, the stored rules stay.
final class DpiBypassEnabledControllerProvider
    extends $NotifierProvider<DpiBypassEnabledController, bool> {
  /// Off hides the whole feature, the stored rules stay.
  DpiBypassEnabledControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dpiBypassEnabledControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dpiBypassEnabledControllerHash();

  @$internal
  @override
  DpiBypassEnabledController create() => DpiBypassEnabledController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$dpiBypassEnabledControllerHash() =>
    r'2db2ce42af1168f6b0c8d9008f8104c7ffae807e';

/// Off hides the whole feature, the stored rules stay.

abstract class _$DpiBypassEnabledController extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Off hides the protocol and port of a rule, the stored rules stay and stop
/// acting.

@ProviderFor(RuleFlowConditionsController)
final ruleFlowConditionsControllerProvider =
    RuleFlowConditionsControllerProvider._();

/// Off hides the protocol and port of a rule, the stored rules stay and stop
/// acting.
final class RuleFlowConditionsControllerProvider
    extends $NotifierProvider<RuleFlowConditionsController, bool> {
  /// Off hides the protocol and port of a rule, the stored rules stay and stop
  /// acting.
  RuleFlowConditionsControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'ruleFlowConditionsControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$ruleFlowConditionsControllerHash();

  @$internal
  @override
  RuleFlowConditionsController create() => RuleFlowConditionsController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$ruleFlowConditionsControllerHash() =>
    r'47582254cbb25c7f92d337680aa5bf567a6d87c0';

/// Off hides the protocol and port of a rule, the stored rules stay and stop
/// acting.

abstract class _$RuleFlowConditionsController extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// One strategy for the application: it describes the box in the middle of
/// this network, which is the same for every name behind it.

@ProviderFor(DpiStrategyController)
final dpiStrategyControllerProvider = DpiStrategyControllerProvider._();

/// One strategy for the application: it describes the box in the middle of
/// this network, which is the same for every name behind it.
final class DpiStrategyControllerProvider
    extends $NotifierProvider<DpiStrategyController, DpiStrategy> {
  /// One strategy for the application: it describes the box in the middle of
  /// this network, which is the same for every name behind it.
  DpiStrategyControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dpiStrategyControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dpiStrategyControllerHash();

  @$internal
  @override
  DpiStrategyController create() => DpiStrategyController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DpiStrategy value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DpiStrategy>(value),
    );
  }
}

String _$dpiStrategyControllerHash() =>
    r'8a2ae84644fb27b5627fa83a1eab5b5384521be3';

/// One strategy for the application: it describes the box in the middle of
/// this network, which is the same for every name behind it.

abstract class _$DpiStrategyController extends $Notifier<DpiStrategy> {
  DpiStrategy build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<DpiStrategy, DpiStrategy>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<DpiStrategy, DpiStrategy>,
              DpiStrategy,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// What the last probe ranked, which the climb walks in place of the ready sets.

@ProviderFor(DpiClimbOrderController)
final dpiClimbOrderControllerProvider = DpiClimbOrderControllerProvider._();

/// What the last probe ranked, which the climb walks in place of the ready sets.
final class DpiClimbOrderControllerProvider
    extends $NotifierProvider<DpiClimbOrderController, List<DpiStrategy>> {
  /// What the last probe ranked, which the climb walks in place of the ready sets.
  DpiClimbOrderControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dpiClimbOrderControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dpiClimbOrderControllerHash();

  @$internal
  @override
  DpiClimbOrderController create() => DpiClimbOrderController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<DpiStrategy> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<DpiStrategy>>(value),
    );
  }
}

String _$dpiClimbOrderControllerHash() =>
    r'e67effea03266edc3d7c26473abe51b4203af1fc';

/// What the last probe ranked, which the climb walks in place of the ready sets.

abstract class _$DpiClimbOrderController extends $Notifier<List<DpiStrategy>> {
  List<DpiStrategy> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<List<DpiStrategy>, List<DpiStrategy>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<List<DpiStrategy>, List<DpiStrategy>>,
              List<DpiStrategy>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Off by default: the cut is paid on every handshake.

@ProviderFor(DpiBypassEverythingController)
final dpiBypassEverythingControllerProvider =
    DpiBypassEverythingControllerProvider._();

/// Off by default: the cut is paid on every handshake.
final class DpiBypassEverythingControllerProvider
    extends $NotifierProvider<DpiBypassEverythingController, bool> {
  /// Off by default: the cut is paid on every handshake.
  DpiBypassEverythingControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dpiBypassEverythingControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dpiBypassEverythingControllerHash();

  @$internal
  @override
  DpiBypassEverythingController create() => DpiBypassEverythingController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$dpiBypassEverythingControllerHash() =>
    r'd34da94d5567aad700ae4da1185484a4885d4f02';

/// Off by default: the cut is paid on every handshake.

abstract class _$DpiBypassEverythingController extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Off by default: a failing name climbs the sets at the cost of a few more
/// dead handshakes.

@ProviderFor(DpiAutoStrategyController)
final dpiAutoStrategyControllerProvider = DpiAutoStrategyControllerProvider._();

/// Off by default: a failing name climbs the sets at the cost of a few more
/// dead handshakes.
final class DpiAutoStrategyControllerProvider
    extends $NotifierProvider<DpiAutoStrategyController, bool> {
  /// Off by default: a failing name climbs the sets at the cost of a few more
  /// dead handshakes.
  DpiAutoStrategyControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dpiAutoStrategyControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dpiAutoStrategyControllerHash();

  @$internal
  @override
  DpiAutoStrategyController create() => DpiAutoStrategyController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$dpiAutoStrategyControllerHash() =>
    r'ed9bb423ec197d968f453a563a62a7bbd8dcfdc4';

/// Off by default: a failing name climbs the sets at the cost of a few more
/// dead handshakes.

abstract class _$DpiAutoStrategyController extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(DpiAutoLearnController)
final dpiAutoLearnControllerProvider = DpiAutoLearnControllerProvider._();

final class DpiAutoLearnControllerProvider
    extends $NotifierProvider<DpiAutoLearnController, bool> {
  DpiAutoLearnControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dpiAutoLearnControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dpiAutoLearnControllerHash();

  @$internal
  @override
  DpiAutoLearnController create() => DpiAutoLearnController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$dpiAutoLearnControllerHash() =>
    r'78da3cd3c081099dbc20fce97d20fb50285941cd';

abstract class _$DpiAutoLearnController extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// None on by default: a device behind no censor pays nothing for them.

@ProviderFor(DpiServicesController)
final dpiServicesControllerProvider = DpiServicesControllerProvider._();

/// None on by default: a device behind no censor pays nothing for them.
final class DpiServicesControllerProvider
    extends $NotifierProvider<DpiServicesController, Set<DpiService>> {
  /// None on by default: a device behind no censor pays nothing for them.
  DpiServicesControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dpiServicesControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dpiServicesControllerHash();

  @$internal
  @override
  DpiServicesController create() => DpiServicesController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Set<DpiService> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Set<DpiService>>(value),
    );
  }
}

String _$dpiServicesControllerHash() =>
    r'56849f44fb87008acfc4f2e9489a35cd16b96e19';

/// None on by default: a device behind no censor pays nothing for them.

abstract class _$DpiServicesController extends $Notifier<Set<DpiService>> {
  Set<DpiService> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Set<DpiService>, Set<DpiService>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Set<DpiService>, Set<DpiService>>,
              Set<DpiService>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// A switch of its own: Telegram is reached by address, with no name to cut.

@ProviderFor(DpiTelegramRelayController)
final dpiTelegramRelayControllerProvider =
    DpiTelegramRelayControllerProvider._();

/// A switch of its own: Telegram is reached by address, with no name to cut.
final class DpiTelegramRelayControllerProvider
    extends $NotifierProvider<DpiTelegramRelayController, bool> {
  /// A switch of its own: Telegram is reached by address, with no name to cut.
  DpiTelegramRelayControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dpiTelegramRelayControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dpiTelegramRelayControllerHash();

  @$internal
  @override
  DpiTelegramRelayController create() => DpiTelegramRelayController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$dpiTelegramRelayControllerHash() =>
    r'e48b08da2a272175ed280c17e4c6ce6ec33b3ee4';

/// A switch of its own: Telegram is reached by address, with no name to cut.

abstract class _$DpiTelegramRelayController extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// For networks that poison DNS for `telegram.org`: a `kwsN.<base>` on a
/// Cloudflare zone resolves to an edge and carries the same WebSocket.

@ProviderFor(DpiTelegramFrontingController)
final dpiTelegramFrontingControllerProvider =
    DpiTelegramFrontingControllerProvider._();

/// For networks that poison DNS for `telegram.org`: a `kwsN.<base>` on a
/// Cloudflare zone resolves to an edge and carries the same WebSocket.
final class DpiTelegramFrontingControllerProvider
    extends $NotifierProvider<DpiTelegramFrontingController, List<String>> {
  /// For networks that poison DNS for `telegram.org`: a `kwsN.<base>` on a
  /// Cloudflare zone resolves to an edge and carries the same WebSocket.
  DpiTelegramFrontingControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dpiTelegramFrontingControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dpiTelegramFrontingControllerHash();

  @$internal
  @override
  DpiTelegramFrontingController create() => DpiTelegramFrontingController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<String>>(value),
    );
  }
}

String _$dpiTelegramFrontingControllerHash() =>
    r'36d0ffb77b6a931f4be60552044ed5c520abe5b8';

/// For networks that poison DNS for `telegram.org`: a `kwsN.<base>` on a
/// Cloudflare zone resolves to an edge and carries the same WebSocket.

abstract class _$DpiTelegramFrontingController extends $Notifier<List<String>> {
  List<String> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<List<String>, List<String>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<List<String>, List<String>>,
              List<String>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Hosts of the person's own Cloudflare Worker, which opens the datacenter
/// the relay names to it.

@ProviderFor(DpiTelegramWorkersController)
final dpiTelegramWorkersControllerProvider =
    DpiTelegramWorkersControllerProvider._();

/// Hosts of the person's own Cloudflare Worker, which opens the datacenter
/// the relay names to it.
final class DpiTelegramWorkersControllerProvider
    extends $NotifierProvider<DpiTelegramWorkersController, List<String>> {
  /// Hosts of the person's own Cloudflare Worker, which opens the datacenter
  /// the relay names to it.
  DpiTelegramWorkersControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dpiTelegramWorkersControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dpiTelegramWorkersControllerHash();

  @$internal
  @override
  DpiTelegramWorkersController create() => DpiTelegramWorkersController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<String>>(value),
    );
  }
}

String _$dpiTelegramWorkersControllerHash() =>
    r'8cfb9962b63039b2e96185166d04f16fa3aefc52';

/// Hosts of the person's own Cloudflare Worker, which opens the datacenter
/// the relay names to it.

abstract class _$DpiTelegramWorkersController extends $Notifier<List<String>> {
  List<String> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<List<String>, List<String>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<List<String>, List<String>>,
              List<String>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(DpiTelegramCommunityController)
final dpiTelegramCommunityControllerProvider =
    DpiTelegramCommunityControllerProvider._();

final class DpiTelegramCommunityControllerProvider
    extends $NotifierProvider<DpiTelegramCommunityController, bool> {
  DpiTelegramCommunityControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dpiTelegramCommunityControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dpiTelegramCommunityControllerHash();

  @$internal
  @override
  DpiTelegramCommunityController create() => DpiTelegramCommunityController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$dpiTelegramCommunityControllerHash() =>
    r'6296b185e7d57e6c5be126df7d5374cc3084cbcc';

abstract class _$DpiTelegramCommunityController extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Desktop: the loopback port the service relays Telegram on.

@ProviderFor(DpiTelegramPortController)
final dpiTelegramPortControllerProvider = DpiTelegramPortControllerProvider._();

/// Desktop: the loopback port the service relays Telegram on.
final class DpiTelegramPortControllerProvider
    extends $NotifierProvider<DpiTelegramPortController, TelegramRelayPort> {
  /// Desktop: the loopback port the service relays Telegram on.
  DpiTelegramPortControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dpiTelegramPortControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dpiTelegramPortControllerHash();

  @$internal
  @override
  DpiTelegramPortController create() => DpiTelegramPortController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(TelegramRelayPort value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<TelegramRelayPort>(value),
    );
  }
}

String _$dpiTelegramPortControllerHash() =>
    r'5b4274f7ca477d0be8927388faf11123d2f97bee';

/// Desktop: the loopback port the service relays Telegram on.

abstract class _$DpiTelegramPortController
    extends $Notifier<TelegramRelayPort> {
  TelegramRelayPort build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<TelegramRelayPort, TelegramRelayPort>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<TelegramRelayPort, TelegramRelayPort>,
              TelegramRelayPort,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// winws2's own arguments for the names written by hand, Windows only. The
/// screen stores only what the service will take.

@ProviderFor(DpiEngineArgumentsController)
final dpiEngineArgumentsControllerProvider =
    DpiEngineArgumentsControllerProvider._();

/// winws2's own arguments for the names written by hand, Windows only. The
/// screen stores only what the service will take.
final class DpiEngineArgumentsControllerProvider
    extends $NotifierProvider<DpiEngineArgumentsController, List<String>> {
  /// winws2's own arguments for the names written by hand, Windows only. The
  /// screen stores only what the service will take.
  DpiEngineArgumentsControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dpiEngineArgumentsControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dpiEngineArgumentsControllerHash();

  @$internal
  @override
  DpiEngineArgumentsController create() => DpiEngineArgumentsController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<String>>(value),
    );
  }
}

String _$dpiEngineArgumentsControllerHash() =>
    r'2939512fe8cb1a3ccb5a906ecadea3d7efeaf0f9';

/// winws2's own arguments for the names written by hand, Windows only. The
/// screen stores only what the service will take.

abstract class _$DpiEngineArgumentsController extends $Notifier<List<String>> {
  List<String> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<List<String>, List<String>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<List<String>, List<String>>,
              List<String>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Windows only, beside the arguments. The screen stores only lists the
/// service will take.

@ProviderFor(DpiEnginePortsController)
final dpiEnginePortsControllerProvider = DpiEnginePortsControllerProvider._();

/// Windows only, beside the arguments. The screen stores only lists the
/// service will take.
final class DpiEnginePortsControllerProvider
    extends $NotifierProvider<DpiEnginePortsController, DpiEnginePorts> {
  /// Windows only, beside the arguments. The screen stores only lists the
  /// service will take.
  DpiEnginePortsControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dpiEnginePortsControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dpiEnginePortsControllerHash();

  @$internal
  @override
  DpiEnginePortsController create() => DpiEnginePortsController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DpiEnginePorts value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DpiEnginePorts>(value),
    );
  }
}

String _$dpiEnginePortsControllerHash() =>
    r'd4f073aa429955d4c0ef4d25429e56e725417267';

/// Windows only, beside the arguments. The screen stores only lists the
/// service will take.

abstract class _$DpiEnginePortsController extends $Notifier<DpiEnginePorts> {
  DpiEnginePorts build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<DpiEnginePorts, DpiEnginePorts>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<DpiEnginePorts, DpiEnginePorts>,
              DpiEnginePorts,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Off by default: it may move the tunnel to another exit, and the walk takes
/// minutes where one attempt takes seconds.

@ProviderFor(ConnectionFallbackEnabledController)
final connectionFallbackEnabledControllerProvider =
    ConnectionFallbackEnabledControllerProvider._();

/// Off by default: it may move the tunnel to another exit, and the walk takes
/// minutes where one attempt takes seconds.
final class ConnectionFallbackEnabledControllerProvider
    extends $NotifierProvider<ConnectionFallbackEnabledController, bool> {
  /// Off by default: it may move the tunnel to another exit, and the walk takes
  /// minutes where one attempt takes seconds.
  ConnectionFallbackEnabledControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'connectionFallbackEnabledControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() =>
      _$connectionFallbackEnabledControllerHash();

  @$internal
  @override
  ConnectionFallbackEnabledController create() =>
      ConnectionFallbackEnabledController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$connectionFallbackEnabledControllerHash() =>
    r'85547ea102884a9b17e1333d2426a54dbefb5d98';

/// Off by default: it may move the tunnel to another exit, and the walk takes
/// minutes where one attempt takes seconds.

abstract class _$ConnectionFallbackEnabledController extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// [FreezeProbeHost.gstatic] by default: the server check already asks it.

@ProviderFor(FreezeProbeHostController)
final freezeProbeHostControllerProvider = FreezeProbeHostControllerProvider._();

/// [FreezeProbeHost.gstatic] by default: the server check already asks it.
final class FreezeProbeHostControllerProvider
    extends $NotifierProvider<FreezeProbeHostController, FreezeProbeHost> {
  /// [FreezeProbeHost.gstatic] by default: the server check already asks it.
  FreezeProbeHostControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'freezeProbeHostControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$freezeProbeHostControllerHash();

  @$internal
  @override
  FreezeProbeHostController create() => FreezeProbeHostController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(FreezeProbeHost value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<FreezeProbeHost>(value),
    );
  }
}

String _$freezeProbeHostControllerHash() =>
    r'bd15fe32d75907a8aa400cf0229d9dce994a2649';

/// [FreezeProbeHost.gstatic] by default: the server check already asks it.

abstract class _$FreezeProbeHostController extends $Notifier<FreezeProbeHost> {
  FreezeProbeHost build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<FreezeProbeHost, FreezeProbeHost>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<FreezeProbeHost, FreezeProbeHost>,
              FreezeProbeHost,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// On Windows the service raises the tunnel again once addresses settle: XRay
/// binds its uplink to an interface and does not roam like WireGuard.

@ProviderFor(ReconnectController)
final reconnectControllerProvider = ReconnectControllerProvider._();

/// On Windows the service raises the tunnel again once addresses settle: XRay
/// binds its uplink to an interface and does not roam like WireGuard.
final class ReconnectControllerProvider
    extends $NotifierProvider<ReconnectController, bool> {
  /// On Windows the service raises the tunnel again once addresses settle: XRay
  /// binds its uplink to an interface and does not roam like WireGuard.
  ReconnectControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'reconnectControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$reconnectControllerHash();

  @$internal
  @override
  ReconnectController create() => ReconnectController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$reconnectControllerHash() =>
    r'b2dd69862fe88357737d948aabdf61ed99c77e74';

/// On Windows the service raises the tunnel again once addresses settle: XRay
/// binds its uplink to an interface and does not roam like WireGuard.

abstract class _$ReconnectController extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The service holds a start until an adapter carries a default route: an
/// adapter raised first gets in the way of joining the network. Windows only.

@ProviderFor(WaitForNetworkController)
final waitForNetworkControllerProvider = WaitForNetworkControllerProvider._();

/// The service holds a start until an adapter carries a default route: an
/// adapter raised first gets in the way of joining the network. Windows only.
final class WaitForNetworkControllerProvider
    extends $NotifierProvider<WaitForNetworkController, bool> {
  /// The service holds a start until an adapter carries a default route: an
  /// adapter raised first gets in the way of joining the network. Windows only.
  WaitForNetworkControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'waitForNetworkControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$waitForNetworkControllerHash();

  @$internal
  @override
  WaitForNetworkController create() => WaitForNetworkController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$waitForNetworkControllerHash() =>
    r'280fea5ea051e6fa3c26600c6b1d5b1d38d00c99';

/// The service holds a start until an adapter carries a default route: an
/// adapter raised first gets in the way of joining the network. Windows only.

abstract class _$WaitForNetworkController extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// A foreground service cannot drop its notification, so this moves it to a
/// minimum-importance channel.

@ProviderFor(QuietNotificationController)
final quietNotificationControllerProvider =
    QuietNotificationControllerProvider._();

/// A foreground service cannot drop its notification, so this moves it to a
/// minimum-importance channel.
final class QuietNotificationControllerProvider
    extends $NotifierProvider<QuietNotificationController, bool> {
  /// A foreground service cannot drop its notification, so this moves it to a
  /// minimum-importance channel.
  QuietNotificationControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'quietNotificationControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$quietNotificationControllerHash();

  @$internal
  @override
  QuietNotificationController create() => QuietNotificationController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$quietNotificationControllerHash() =>
    r'5606be47f05542da92fa9f830e5262c98af856ce';

/// A foreground service cannot drop its notification, so this moves it to a
/// minimum-importance channel.

abstract class _$QuietNotificationController extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Travels with the session's config, which a running session takes at once.

@ProviderFor(NotificationPartsController)
final notificationPartsControllerProvider =
    NotificationPartsControllerProvider._();

/// Travels with the session's config, which a running session takes at once.
final class NotificationPartsControllerProvider
    extends $NotifierProvider<NotificationPartsController, NotificationParts> {
  /// Travels with the session's config, which a running session takes at once.
  NotificationPartsControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'notificationPartsControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$notificationPartsControllerHash();

  @$internal
  @override
  NotificationPartsController create() => NotificationPartsController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(NotificationParts value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<NotificationParts>(value),
    );
  }
}

String _$notificationPartsControllerHash() =>
    r'cce002603185580464a5697fb20dc28549f43aa5';

/// Travels with the session's config, which a running session takes at once.

abstract class _$NotificationPartsController
    extends $Notifier<NotificationParts> {
  NotificationParts build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<NotificationParts, NotificationParts>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<NotificationParts, NotificationParts>,
              NotificationParts,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Null where it cannot be told.

@ProviderFor(notificationLiveUpdateSupported)
final notificationLiveUpdateSupportedProvider =
    NotificationLiveUpdateSupportedProvider._();

/// Null where it cannot be told.

final class NotificationLiveUpdateSupportedProvider
    extends $FunctionalProvider<AsyncValue<bool?>, bool?, FutureOr<bool?>>
    with $FutureModifier<bool?>, $FutureProvider<bool?> {
  /// Null where it cannot be told.
  NotificationLiveUpdateSupportedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'notificationLiveUpdateSupportedProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$notificationLiveUpdateSupportedHash();

  @$internal
  @override
  $FutureProviderElement<bool?> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<bool?> create(Ref ref) {
    return notificationLiveUpdateSupported(ref);
  }
}

String _$notificationLiveUpdateSupportedHash() =>
    r'3a285c80807288b2245e7379151e23133c80abb6';

/// Read by every SSH connection as it opens, so a change needs no restart.

@ProviderFor(SshAsOpenSshController)
final sshAsOpenSshControllerProvider = SshAsOpenSshControllerProvider._();

/// Read by every SSH connection as it opens, so a change needs no restart.
final class SshAsOpenSshControllerProvider
    extends $NotifierProvider<SshAsOpenSshController, bool> {
  /// Read by every SSH connection as it opens, so a change needs no restart.
  SshAsOpenSshControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sshAsOpenSshControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sshAsOpenSshControllerHash();

  @$internal
  @override
  SshAsOpenSshController create() => SshAsOpenSshController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$sshAsOpenSshControllerHash() =>
    r'c3cc29e75c58a7090788fc4f99cde00bf017f99e';

/// Read by every SSH connection as it opens, so a change needs no restart.

abstract class _$SshAsOpenSshController extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// On by default: a subscription that ends unnoticed takes the servers with it.

@ProviderFor(SubscriptionRemindersController)
final subscriptionRemindersControllerProvider =
    SubscriptionRemindersControllerProvider._();

/// On by default: a subscription that ends unnoticed takes the servers with it.
final class SubscriptionRemindersControllerProvider
    extends $NotifierProvider<SubscriptionRemindersController, bool> {
  /// On by default: a subscription that ends unnoticed takes the servers with it.
  SubscriptionRemindersControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'subscriptionRemindersControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$subscriptionRemindersControllerHash();

  @$internal
  @override
  SubscriptionRemindersController create() => SubscriptionRemindersController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$subscriptionRemindersControllerHash() =>
    r'bef5ced216a5beb9e5ae4f6da88ecfdea6ac6ea6';

/// On by default: a subscription that ends unnoticed takes the servers with it.

abstract class _$SubscriptionRemindersController extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// A desktop has nothing to answer with: `HapticFeedback` there does nothing.

@ProviderFor(hapticsSupported)
final hapticsSupportedProvider = HapticsSupportedProvider._();

/// A desktop has nothing to answer with: `HapticFeedback` there does nothing.

final class HapticsSupportedProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// A desktop has nothing to answer with: `HapticFeedback` there does nothing.
  HapticsSupportedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'hapticsSupportedProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$hapticsSupportedHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return hapticsSupported(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$hapticsSupportedHash() => r'2c5ac07ce668a98febba1c5e9b72b6fc083c8d0a';

@ProviderFor(HapticsController)
final hapticsControllerProvider = HapticsControllerProvider._();

final class HapticsControllerProvider
    extends $NotifierProvider<HapticsController, bool> {
  HapticsControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'hapticsControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$hapticsControllerHash();

  @$internal
  @override
  HapticsController create() => HapticsController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$hapticsControllerHash() => r'e7836baa57e427e7a165932ae3a374d427deb7e7';

abstract class _$HapticsController extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Whether a `verqis://` link may ask to run a command. Each one still asks.

@ProviderFor(LinkActionsController)
final linkActionsControllerProvider = LinkActionsControllerProvider._();

/// Whether a `verqis://` link may ask to run a command. Each one still asks.
final class LinkActionsControllerProvider
    extends $NotifierProvider<LinkActionsController, bool> {
  /// Whether a `verqis://` link may ask to run a command. Each one still asks.
  LinkActionsControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'linkActionsControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$linkActionsControllerHash();

  @$internal
  @override
  LinkActionsController create() => LinkActionsController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$linkActionsControllerHash() =>
    r'aa4912be54448448ecf5b94dffd316a430256c01';

/// Whether a `verqis://` link may ask to run a command. Each one still asks.

abstract class _$LinkActionsController extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(LocalNetworkController)
final localNetworkControllerProvider = LocalNetworkControllerProvider._();

final class LocalNetworkControllerProvider
    extends $NotifierProvider<LocalNetworkController, bool> {
  LocalNetworkControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'localNetworkControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$localNetworkControllerHash();

  @$internal
  @override
  LocalNetworkController create() => LocalNetworkController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$localNetworkControllerHash() =>
    r'da5edbbdc4d4d395b0873146fd60cd842904d199';

abstract class _$LocalNetworkController extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// [Ipv6Mode.block] by default: server configs claim `::/0` with no address of
/// that family.

@ProviderFor(Ipv6ModeController)
final ipv6ModeControllerProvider = Ipv6ModeControllerProvider._();

/// [Ipv6Mode.block] by default: server configs claim `::/0` with no address of
/// that family.
final class Ipv6ModeControllerProvider
    extends $NotifierProvider<Ipv6ModeController, Ipv6Mode> {
  /// [Ipv6Mode.block] by default: server configs claim `::/0` with no address of
  /// that family.
  Ipv6ModeControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'ipv6ModeControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$ipv6ModeControllerHash();

  @$internal
  @override
  Ipv6ModeController create() => Ipv6ModeController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Ipv6Mode value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Ipv6Mode>(value),
    );
  }
}

String _$ipv6ModeControllerHash() =>
    r'd4308c096ceb008c8de84db2c2bff0f7c528ac84';

/// [Ipv6Mode.block] by default: server configs claim `::/0` with no address of
/// that family.

abstract class _$Ipv6ModeController extends $Notifier<Ipv6Mode> {
  Ipv6Mode build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Ipv6Mode, Ipv6Mode>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Ipv6Mode, Ipv6Mode>,
              Ipv6Mode,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Android only: on Windows the socket under the engine is created by a file
/// this project does not own.

@ProviderFor(DualPathController)
final dualPathControllerProvider = DualPathControllerProvider._();

/// Android only: on Windows the socket under the engine is created by a file
/// this project does not own.
final class DualPathControllerProvider
    extends $NotifierProvider<DualPathController, DualPathMode> {
  /// Android only: on Windows the socket under the engine is created by a file
  /// this project does not own.
  DualPathControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dualPathControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dualPathControllerHash();

  @$internal
  @override
  DualPathController create() => DualPathController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DualPathMode value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DualPathMode>(value),
    );
  }
}

String _$dualPathControllerHash() =>
    r'f0948615b5c7862a3146eb7ddcb3d57cdff8a45a';

/// Android only: on Windows the socket under the engine is created by a file
/// this project does not own.

abstract class _$DualPathController extends $Notifier<DualPathMode> {
  DualPathMode build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<DualPathMode, DualPathMode>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<DualPathMode, DualPathMode>,
              DualPathMode,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Reset with the rest of the settings and never otherwise: a repeated
/// question stops being read.

@ProviderFor(ExperimentalAcceptanceController)
final experimentalAcceptanceControllerProvider =
    ExperimentalAcceptanceControllerProvider._();

/// Reset with the rest of the settings and never otherwise: a repeated
/// question stops being read.
final class ExperimentalAcceptanceControllerProvider
    extends
        $NotifierProvider<
          ExperimentalAcceptanceController,
          Set<ExperimentalFeature>
        > {
  /// Reset with the rest of the settings and never otherwise: a repeated
  /// question stops being read.
  ExperimentalAcceptanceControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'experimentalAcceptanceControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$experimentalAcceptanceControllerHash();

  @$internal
  @override
  ExperimentalAcceptanceController create() =>
      ExperimentalAcceptanceController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Set<ExperimentalFeature> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Set<ExperimentalFeature>>(value),
    );
  }
}

String _$experimentalAcceptanceControllerHash() =>
    r'2b36b0e88558c2f0959924adbb78807a8b9a43ac';

/// Reset with the rest of the settings and never otherwise: a repeated
/// question stops being read.

abstract class _$ExperimentalAcceptanceController
    extends $Notifier<Set<ExperimentalFeature>> {
  Set<ExperimentalFeature> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref as $Ref<Set<ExperimentalFeature>, Set<ExperimentalFeature>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Set<ExperimentalFeature>, Set<ExperimentalFeature>>,
              Set<ExperimentalFeature>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(AutoConnectController)
final autoConnectControllerProvider = AutoConnectControllerProvider._();

final class AutoConnectControllerProvider
    extends $NotifierProvider<AutoConnectController, bool> {
  AutoConnectControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'autoConnectControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$autoConnectControllerHash();

  @$internal
  @override
  AutoConnectController create() => AutoConnectController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$autoConnectControllerHash() =>
    r'53b7f893cd115ee06a30f4174fde0bfd1fb61161';

abstract class _$AutoConnectController extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Whether the boot receiver refused the last choice it was told, as opposed
/// to what was chosen.

@ProviderFor(AutoConnectRefused)
final autoConnectRefusedProvider = AutoConnectRefusedProvider._();

/// Whether the boot receiver refused the last choice it was told, as opposed
/// to what was chosen.
final class AutoConnectRefusedProvider
    extends $NotifierProvider<AutoConnectRefused, bool> {
  /// Whether the boot receiver refused the last choice it was told, as opposed
  /// to what was chosen.
  AutoConnectRefusedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'autoConnectRefusedProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$autoConnectRefusedHash();

  @$internal
  @override
  AutoConnectRefused create() => AutoConnectRefused();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$autoConnectRefusedHash() =>
    r'e8a00e0b17a413fd97f6a0e82f593de366b67357';

/// Whether the boot receiver refused the last choice it was told, as opposed
/// to what was chosen.

abstract class _$AutoConnectRefused extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(LanguageController)
final languageControllerProvider = LanguageControllerProvider._();

final class LanguageControllerProvider
    extends $NotifierProvider<LanguageController, AppLanguage> {
  LanguageControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'languageControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$languageControllerHash();

  @$internal
  @override
  LanguageController create() => LanguageController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AppLanguage value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AppLanguage>(value),
    );
  }
}

String _$languageControllerHash() =>
    r'e0353554ad891a7ee29203f03117f9c712549472';

abstract class _$LanguageController extends $Notifier<AppLanguage> {
  AppLanguage build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AppLanguage, AppLanguage>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AppLanguage, AppLanguage>,
              AppLanguage,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
