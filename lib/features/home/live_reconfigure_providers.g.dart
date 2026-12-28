// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'live_reconfigure_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// How long a series of edits settles before the session is handed the
/// result. Zero outside a real run, so that no test waits out a timer.

@ProviderFor(reconfigureSettle)
final reconfigureSettleProvider = ReconfigureSettleProvider._();

/// How long a series of edits settles before the session is handed the
/// result. Zero outside a real run, so that no test waits out a timer.

final class ReconfigureSettleProvider
    extends $FunctionalProvider<Duration, Duration, Duration>
    with $Provider<Duration> {
  /// How long a series of edits settles before the session is handed the
  /// result. Zero outside a real run, so that no test waits out a timer.
  ReconfigureSettleProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'reconfigureSettleProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$reconfigureSettleHash();

  @$internal
  @override
  $ProviderElement<Duration> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  Duration create(Ref ref) {
    return reconfigureSettle(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Duration value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Duration>(value),
    );
  }
}

String _$reconfigureSettleHash() => r'152dd727e12c984e54a40a44350e42ab29cae380';

/// The digest of an edit the connected session does not carry yet. Another
/// server or protocol is not an edit. A tunnel held down by trusted networks
/// names no config, so every edit is sent to it.

@ProviderFor(unsentConfigDigest)
final unsentConfigDigestProvider = UnsentConfigDigestProvider._();

/// The digest of an edit the connected session does not carry yet. Another
/// server or protocol is not an edit. A tunnel held down by trusted networks
/// names no config, so every edit is sent to it.

final class UnsentConfigDigestProvider
    extends $FunctionalProvider<String?, String?, String?>
    with $Provider<String?> {
  /// The digest of an edit the connected session does not carry yet. Another
  /// server or protocol is not an edit. A tunnel held down by trusted networks
  /// names no config, so every edit is sent to it.
  UnsentConfigDigestProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'unsentConfigDigestProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$unsentConfigDigestHash();

  @$internal
  @override
  $ProviderElement<String?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  String? create(Ref ref) {
    return unsentConfigDigest(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(String? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<String?>(value),
    );
  }
}

String _$unsentConfigDigestHash() =>
    r'308b7464ea191aeee5480078d995973414d68782';

/// What this window raised, unless the platform's digest says the session has
/// moved since: then, and for a session raised elsewhere, the platform's word.

@ProviderFor(sessionWay)
final sessionWayProvider = SessionWayProvider._();

/// What this window raised, unless the platform's digest says the session has
/// moved since: then, and for a session raised elsewhere, the platform's word.

final class SessionWayProvider
    extends $FunctionalProvider<SessionWay, SessionWay, SessionWay>
    with $Provider<SessionWay> {
  /// What this window raised, unless the platform's digest says the session has
  /// moved since: then, and for a session raised elsewhere, the platform's word.
  SessionWayProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sessionWayProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sessionWayHash();

  @$internal
  @override
  $ProviderElement<SessionWay> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  SessionWay create(Ref ref) {
    return sessionWay(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SessionWay value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SessionWay>(value),
    );
  }
}

String _$sessionWayHash() => r'5601f9d663377f613379d30d85a2c83d86ae56e7';

/// Whether the session up runs the chosen server by its chosen way in.

@ProviderFor(sessionOnActiveServer)
final sessionOnActiveServerProvider = SessionOnActiveServerProvider._();

/// Whether the session up runs the chosen server by its chosen way in.

final class SessionOnActiveServerProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Whether the session up runs the chosen server by its chosen way in.
  SessionOnActiveServerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sessionOnActiveServerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sessionOnActiveServerHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return sessionOnActiveServer(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$sessionOnActiveServerHash() =>
    r'7f05e599487a3c9eb02e1e22a0d8e1ff2466e142';

/// The base a network's rule moved the connected session from, and the digest
/// of its config as built now: an edit of the base alone leaves the session's
/// own digest as it was.

@ProviderFor(sessionNetworkBase)
final sessionNetworkBaseProvider = SessionNetworkBaseProvider._();

/// The base a network's rule moved the connected session from, and the digest
/// of its config as built now: an edit of the base alone leaves the session's
/// own digest as it was.

final class SessionNetworkBaseProvider
    extends
        $FunctionalProvider<
          ({String digest, String serverId})?,
          ({String digest, String serverId})?,
          ({String digest, String serverId})?
        >
    with $Provider<({String digest, String serverId})?> {
  /// The base a network's rule moved the connected session from, and the digest
  /// of its config as built now: an edit of the base alone leaves the session's
  /// own digest as it was.
  SessionNetworkBaseProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sessionNetworkBaseProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sessionNetworkBaseHash();

  @$internal
  @override
  $ProviderElement<({String digest, String serverId})?> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  ({String digest, String serverId})? create(Ref ref) {
    return sessionNetworkBase(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(({String digest, String serverId})? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<({String digest, String serverId})?>(
        value,
      ),
    );
  }
}

String _$sessionNetworkBaseHash() =>
    r'020c2a8ca3218c06e0bfc9e9f7da05d780c29746';

/// Hands a changed config to the live session, which takes what it can while
/// up. The state is a config the session refused: that one waits for a
/// reconnect, and the notice says so and why.

@ProviderFor(LiveReconfigure)
final liveReconfigureProvider = LiveReconfigureProvider._();

/// Hands a changed config to the live session, which takes what it can while
/// up. The state is a config the session refused: that one waits for a
/// reconnect, and the notice says so and why.
final class LiveReconfigureProvider
    extends $NotifierProvider<LiveReconfigure, LiveRefusal?> {
  /// Hands a changed config to the live session, which takes what it can while
  /// up. The state is a config the session refused: that one waits for a
  /// reconnect, and the notice says so and why.
  LiveReconfigureProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'liveReconfigureProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$liveReconfigureHash();

  @$internal
  @override
  LiveReconfigure create() => LiveReconfigure();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(LiveRefusal? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<LiveRefusal?>(value),
    );
  }
}

String _$liveReconfigureHash() => r'565fbc22a4b12f0283a91f09a9e43fb70e5d4ba7';

/// Hands a changed config to the live session, which takes what it can while
/// up. The state is a config the session refused: that one waits for a
/// reconnect, and the notice says so and why.

abstract class _$LiveReconfigure extends $Notifier<LiveRefusal?> {
  LiveRefusal? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<LiveRefusal?, LiveRefusal?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<LiveRefusal?, LiveRefusal?>,
              LiveRefusal?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The server a network's rule moved the session from, by the [container] it
/// was entered by. Null once the server is gone.

@ProviderFor(networkBaseConfig)
final networkBaseConfigProvider = NetworkBaseConfigFamily._();

/// The server a network's rule moved the session from, by the [container] it
/// was entered by. Null once the server is gone.

final class NetworkBaseConfigProvider
    extends
        $FunctionalProvider<
          Result<Map<String, Object?>>?,
          Result<Map<String, Object?>>?,
          Result<Map<String, Object?>>?
        >
    with $Provider<Result<Map<String, Object?>>?> {
  /// The server a network's rule moved the session from, by the [container] it
  /// was entered by. Null once the server is gone.
  NetworkBaseConfigProvider._({
    required NetworkBaseConfigFamily super.from,
    required (String, {String? container}) super.argument,
  }) : super(
         retry: null,
         name: r'networkBaseConfigProvider',
         isAutoDispose: false,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$networkBaseConfigHash();

  @override
  String toString() {
    return r'networkBaseConfigProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $ProviderElement<Result<Map<String, Object?>>?> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  Result<Map<String, Object?>>? create(Ref ref) {
    final argument = this.argument as (String, {String? container});
    return networkBaseConfig(ref, argument.$1, container: argument.container);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Result<Map<String, Object?>>? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Result<Map<String, Object?>>?>(
        value,
      ),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is NetworkBaseConfigProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$networkBaseConfigHash() => r'30c31ebd60eb461fa40fcd823831e5d5f7a8fd90';

/// The server a network's rule moved the session from, by the [container] it
/// was entered by. Null once the server is gone.

final class NetworkBaseConfigFamily extends $Family
    with
        $FunctionalFamilyOverride<
          Result<Map<String, Object?>>?,
          (String, {String? container})
        > {
  NetworkBaseConfigFamily._()
    : super(
        retry: null,
        name: r'networkBaseConfigProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: false,
      );

  /// The server a network's rule moved the session from, by the [container] it
  /// was entered by. Null once the server is gone.

  NetworkBaseConfigProvider call(String serverId, {String? container}) =>
      NetworkBaseConfigProvider._(
        argument: (serverId, container: container),
        from: this,
      );

  @override
  String toString() => r'networkBaseConfigProvider';
}

/// The protocols a person chose for servers the session was not on. The base
/// of the network rules follows such a choice, and not one the window made
/// after a rule.

@ProviderFor(ProtocolsChosenAway)
final protocolsChosenAwayProvider = ProtocolsChosenAwayProvider._();

/// The protocols a person chose for servers the session was not on. The base
/// of the network rules follows such a choice, and not one the window made
/// after a rule.
final class ProtocolsChosenAwayProvider
    extends $NotifierProvider<ProtocolsChosenAway, Map<String, String>> {
  /// The protocols a person chose for servers the session was not on. The base
  /// of the network rules follows such a choice, and not one the window made
  /// after a rule.
  ProtocolsChosenAwayProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'protocolsChosenAwayProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$protocolsChosenAwayHash();

  @$internal
  @override
  ProtocolsChosenAway create() => ProtocolsChosenAway();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Map<String, String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Map<String, String>>(value),
    );
  }
}

String _$protocolsChosenAwayHash() =>
    r'1caf5c1f5155789a4c424fa4d563a9513b038c69';

/// The protocols a person chose for servers the session was not on. The base
/// of the network rules follows such a choice, and not one the window made
/// after a rule.

abstract class _$ProtocolsChosenAway extends $Notifier<Map<String, String>> {
  Map<String, String> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Map<String, String>, Map<String, String>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Map<String, String>, Map<String, String>>,
              Map<String, String>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The digest of a config a live session took with other traffic rules, for
/// the notice that flows already open keep the way they were given.

@ProviderFor(RulesTakenLive)
final rulesTakenLiveProvider = RulesTakenLiveProvider._();

/// The digest of a config a live session took with other traffic rules, for
/// the notice that flows already open keep the way they were given.
final class RulesTakenLiveProvider
    extends $NotifierProvider<RulesTakenLive, String?> {
  /// The digest of a config a live session took with other traffic rules, for
  /// the notice that flows already open keep the way they were given.
  RulesTakenLiveProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'rulesTakenLiveProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$rulesTakenLiveHash();

  @$internal
  @override
  RulesTakenLive create() => RulesTakenLive();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(String? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<String?>(value),
    );
  }
}

String _$rulesTakenLiveHash() => r'f36474a7583a1277eb50d5d16afb9f924e919a04';

/// The digest of a config a live session took with other traffic rules, for
/// the notice that flows already open keep the way they were given.

abstract class _$RulesTakenLive extends $Notifier<String?> {
  String? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<String?, String?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<String?, String?>,
              String?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The notices said while a screen listens to a series of edits. Leaving the
/// screen ends the series.

@ProviderFor(SessionNoticesSaid)
final sessionNoticesSaidProvider = SessionNoticesSaidProvider._();

/// The notices said while a screen listens to a series of edits. Leaving the
/// screen ends the series.
final class SessionNoticesSaidProvider
    extends $NotifierProvider<SessionNoticesSaid, Set<SessionNotice>> {
  /// The notices said while a screen listens to a series of edits. Leaving the
  /// screen ends the series.
  SessionNoticesSaidProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sessionNoticesSaidProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sessionNoticesSaidHash();

  @$internal
  @override
  SessionNoticesSaid create() => SessionNoticesSaid();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Set<SessionNotice> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Set<SessionNotice>>(value),
    );
  }
}

String _$sessionNoticesSaidHash() =>
    r'a5e214eda3170afcf484c27f9e19cbb0d81e3cb1';

/// The notices said while a screen listens to a series of edits. Leaving the
/// screen ends the series.

abstract class _$SessionNoticesSaid extends $Notifier<Set<SessionNotice>> {
  Set<SessionNotice> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Set<SessionNotice>, Set<SessionNotice>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Set<SessionNotice>, Set<SessionNotice>>,
              Set<SessionNotice>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
