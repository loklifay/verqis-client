// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'telegram_community_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// A seam so tests need no network.

@ProviderFor(telegramCommunityFetch)
final telegramCommunityFetchProvider = TelegramCommunityFetchProvider._();

/// A seam so tests need no network.

final class TelegramCommunityFetchProvider
    extends
        $FunctionalProvider<
          TelegramCommunityFetch,
          TelegramCommunityFetch,
          TelegramCommunityFetch
        >
    with $Provider<TelegramCommunityFetch> {
  /// A seam so tests need no network.
  TelegramCommunityFetchProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'telegramCommunityFetchProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$telegramCommunityFetchHash();

  @$internal
  @override
  $ProviderElement<TelegramCommunityFetch> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  TelegramCommunityFetch create(Ref ref) {
    return telegramCommunityFetch(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(TelegramCommunityFetch value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<TelegramCommunityFetch>(value),
    );
  }
}

String _$telegramCommunityFetchHash() =>
    r'1f6e2ef467e8cf4a06ce3a17cc670e260ae5a502';

/// The shared zones as last fetched, or as this build carries them.

@ProviderFor(TelegramCommunityDomainsController)
final telegramCommunityDomainsControllerProvider =
    TelegramCommunityDomainsControllerProvider._();

/// The shared zones as last fetched, or as this build carries them.
final class TelegramCommunityDomainsControllerProvider
    extends
        $NotifierProvider<TelegramCommunityDomainsController, List<String>> {
  /// The shared zones as last fetched, or as this build carries them.
  TelegramCommunityDomainsControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'telegramCommunityDomainsControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() =>
      _$telegramCommunityDomainsControllerHash();

  @$internal
  @override
  TelegramCommunityDomainsController create() =>
      TelegramCommunityDomainsController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<String>>(value),
    );
  }
}

String _$telegramCommunityDomainsControllerHash() =>
    r'31ac050716fdca344098d930f949125c096a7aaa';

/// The shared zones as last fetched, or as this build carries them.

abstract class _$TelegramCommunityDomainsController
    extends $Notifier<List<String>> {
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

/// What the relay tries before `kwsN.web.telegram.org`, as the screen shows it.

@ProviderFor(telegramEndpoints)
final telegramEndpointsProvider = TelegramEndpointsProvider._();

/// What the relay tries before `kwsN.web.telegram.org`, as the screen shows it.

final class TelegramEndpointsProvider
    extends
        $FunctionalProvider<
          TelegramEndpoints,
          TelegramEndpoints,
          TelegramEndpoints
        >
    with $Provider<TelegramEndpoints> {
  /// What the relay tries before `kwsN.web.telegram.org`, as the screen shows it.
  TelegramEndpointsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'telegramEndpointsProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$telegramEndpointsHash();

  @$internal
  @override
  $ProviderElement<TelegramEndpoints> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  TelegramEndpoints create(Ref ref) {
    return telegramEndpoints(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(TelegramEndpoints value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<TelegramEndpoints>(value),
    );
  }
}

String _$telegramEndpointsHash() => r'21a44f42807fc6e39eaef4e29b08cea6a705d77c';
