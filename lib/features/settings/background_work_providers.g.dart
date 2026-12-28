// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'background_work_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Only Android stops an app to save the battery behind a running tunnel.

@ProviderFor(backgroundWorkSupported)
final backgroundWorkSupportedProvider = BackgroundWorkSupportedProvider._();

/// Only Android stops an app to save the battery behind a running tunnel.

final class BackgroundWorkSupportedProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Only Android stops an app to save the battery behind a running tunnel.
  BackgroundWorkSupportedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'backgroundWorkSupportedProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$backgroundWorkSupportedHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return backgroundWorkSupported(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$backgroundWorkSupportedHash() =>
    r'7edf6945b54fcdfc31bcd4ded5919ccd4c488ba2';

/// Asked again on every resume: the answer is given on a system screen that
/// nothing here hears from.

@ProviderFor(backgroundWorkAllowed)
final backgroundWorkAllowedProvider = BackgroundWorkAllowedProvider._();

/// Asked again on every resume: the answer is given on a system screen that
/// nothing here hears from.

final class BackgroundWorkAllowedProvider
    extends $FunctionalProvider<AsyncValue<bool>, bool, FutureOr<bool>>
    with $FutureModifier<bool>, $FutureProvider<bool> {
  /// Asked again on every resume: the answer is given on a system screen that
  /// nothing here hears from.
  BackgroundWorkAllowedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'backgroundWorkAllowedProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$backgroundWorkAllowedHash();

  @$internal
  @override
  $FutureProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<bool> create(Ref ref) {
    return backgroundWorkAllowed(ref);
  }
}

String _$backgroundWorkAllowedHash() =>
    r'bea9fd25bfd40ae146eade75ba54ab74742a4660';
