// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'xray_sets_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// An unreadable store must leave the settings screen working without the
/// list.

@ProviderFor(SavedXraySetsController)
final savedXraySetsControllerProvider = SavedXraySetsControllerProvider._();

/// An unreadable store must leave the settings screen working without the
/// list.
final class SavedXraySetsControllerProvider
    extends $AsyncNotifierProvider<SavedXraySetsController, SavedXraySets> {
  /// An unreadable store must leave the settings screen working without the
  /// list.
  SavedXraySetsControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'savedXraySetsControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$savedXraySetsControllerHash();

  @$internal
  @override
  SavedXraySetsController create() => SavedXraySetsController();
}

String _$savedXraySetsControllerHash() =>
    r'ef5b535b44e9be1f0766a0e95b9eb35d320caa22';

/// An unreadable store must leave the settings screen working without the
/// list.

abstract class _$SavedXraySetsController extends $AsyncNotifier<SavedXraySets> {
  FutureOr<SavedXraySets> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<SavedXraySets>, SavedXraySets>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<SavedXraySets>, SavedXraySets>,
              AsyncValue<SavedXraySets>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
