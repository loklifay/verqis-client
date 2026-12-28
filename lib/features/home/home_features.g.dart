// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'home_features.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The features whose setting this platform offers, in a fixed order, so an
/// icon keeps its place whether it is on or not.

@ProviderFor(homeFeatures)
final homeFeaturesProvider = HomeFeaturesProvider._();

/// The features whose setting this platform offers, in a fixed order, so an
/// icon keeps its place whether it is on or not.

final class HomeFeaturesProvider
    extends
        $FunctionalProvider<
          List<HomeFeatureState>,
          List<HomeFeatureState>,
          List<HomeFeatureState>
        >
    with $Provider<List<HomeFeatureState>> {
  /// The features whose setting this platform offers, in a fixed order, so an
  /// icon keeps its place whether it is on or not.
  HomeFeaturesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'homeFeaturesProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$homeFeaturesHash();

  @$internal
  @override
  $ProviderElement<List<HomeFeatureState>> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  List<HomeFeatureState> create(Ref ref) {
    return homeFeatures(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<HomeFeatureState> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<HomeFeatureState>>(value),
    );
  }
}

String _$homeFeaturesHash() => r'78c3b7a7e2a37c0bea49ae3909d89190bbc99b30';
