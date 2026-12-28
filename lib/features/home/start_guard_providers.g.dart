// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'start_guard_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Keeps the automatic connection from taking the same engine down at every
/// start of the application.

@ProviderFor(StartGuardController)
final startGuardControllerProvider = StartGuardControllerProvider._();

/// Keeps the automatic connection from taking the same engine down at every
/// start of the application.
final class StartGuardControllerProvider
    extends $NotifierProvider<StartGuardController, StartRecord> {
  /// Keeps the automatic connection from taking the same engine down at every
  /// start of the application.
  StartGuardControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'startGuardControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$startGuardControllerHash();

  @$internal
  @override
  StartGuardController create() => StartGuardController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(StartRecord value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<StartRecord>(value),
    );
  }
}

String _$startGuardControllerHash() =>
    r'6b84a2bf8d21bf5d17a75ac954dd305d202ef36c';

/// Keeps the automatic connection from taking the same engine down at every
/// start of the application.

abstract class _$StartGuardController extends $Notifier<StartRecord> {
  StartRecord build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<StartRecord, StartRecord>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<StartRecord, StartRecord>,
              StartRecord,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(automaticConnectionHeldBack)
final automaticConnectionHeldBackProvider =
    AutomaticConnectionHeldBackProvider._();

final class AutomaticConnectionHeldBackProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  AutomaticConnectionHeldBackProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'automaticConnectionHeldBackProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$automaticConnectionHeldBackHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return automaticConnectionHeldBack(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$automaticConnectionHeldBackHash() =>
    r'd3701b1c8a1ccb1a69609a3892317f28ec5cba0d';
