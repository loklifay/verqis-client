// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'telegram_relay_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Replaced in tests, which must not open connections.

@ProviderFor(telegramCheck)
final telegramCheckProvider = TelegramCheckProvider._();

/// Replaced in tests, which must not open connections.

final class TelegramCheckProvider
    extends $FunctionalProvider<TelegramCheck, TelegramCheck, TelegramCheck>
    with $Provider<TelegramCheck> {
  /// Replaced in tests, which must not open connections.
  TelegramCheckProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'telegramCheckProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$telegramCheckHash();

  @$internal
  @override
  $ProviderElement<TelegramCheck> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  TelegramCheck create(Ref ref) {
    return telegramCheck(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(TelegramCheck value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<TelegramCheck>(value),
    );
  }
}

String _$telegramCheckHash() => r'eee72ad4009fbbadcaef43e5a284085cabdaf664';

/// Forgotten with the screen: an answer is about the network of the moment.

@ProviderFor(TelegramCheckController)
final telegramCheckControllerProvider = TelegramCheckControllerProvider._();

/// Forgotten with the screen: an answer is about the network of the moment.
final class TelegramCheckControllerProvider
    extends $NotifierProvider<TelegramCheckController, TelegramCheckState> {
  /// Forgotten with the screen: an answer is about the network of the moment.
  TelegramCheckControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'telegramCheckControllerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$telegramCheckControllerHash();

  @$internal
  @override
  TelegramCheckController create() => TelegramCheckController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(TelegramCheckState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<TelegramCheckState>(value),
    );
  }
}

String _$telegramCheckControllerHash() =>
    r'995ec790f35910efb1ead6223d6d722072d30b3c';

/// Forgotten with the screen: an answer is about the network of the moment.

abstract class _$TelegramCheckController extends $Notifier<TelegramCheckState> {
  TelegramCheckState build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<TelegramCheckState, TelegramCheckState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<TelegramCheckState, TelegramCheckState>,
              TelegramCheckState,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Desktop: read again by the card on screen, since the port changes with no
/// request of the window's as the kill switch holds it or another program
/// takes it.

@ProviderFor(telegramRelayStatus)
final telegramRelayStatusProvider = TelegramRelayStatusProvider._();

/// Desktop: read again by the card on screen, since the port changes with no
/// request of the window's as the kill switch holds it or another program
/// takes it.

final class TelegramRelayStatusProvider
    extends
        $FunctionalProvider<
          AsyncValue<TelegramRelayStatus>,
          TelegramRelayStatus,
          FutureOr<TelegramRelayStatus>
        >
    with
        $FutureModifier<TelegramRelayStatus>,
        $FutureProvider<TelegramRelayStatus> {
  /// Desktop: read again by the card on screen, since the port changes with no
  /// request of the window's as the kill switch holds it or another program
  /// takes it.
  TelegramRelayStatusProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'telegramRelayStatusProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$telegramRelayStatusHash();

  @$internal
  @override
  $FutureProviderElement<TelegramRelayStatus> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<TelegramRelayStatus> create(Ref ref) {
    return telegramRelayStatus(ref);
  }
}

String _$telegramRelayStatusHash() =>
    r'f3690c669cb6b6e329d07523c4dc1d3d7d824fcb';
