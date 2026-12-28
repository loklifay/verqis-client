// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'awg_sets_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// An unreadable store must leave the generator working without the list.

@ProviderFor(SavedAwgSetsController)
final savedAwgSetsControllerProvider = SavedAwgSetsControllerProvider._();

/// An unreadable store must leave the generator working without the list.
final class SavedAwgSetsControllerProvider
    extends $AsyncNotifierProvider<SavedAwgSetsController, SavedAwgSets> {
  /// An unreadable store must leave the generator working without the list.
  SavedAwgSetsControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'savedAwgSetsControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$savedAwgSetsControllerHash();

  @$internal
  @override
  SavedAwgSetsController create() => SavedAwgSetsController();
}

String _$savedAwgSetsControllerHash() =>
    r'7da64aaf2f809cf30b4504b14ec33977abe35d0c';

/// An unreadable store must leave the generator working without the list.

abstract class _$SavedAwgSetsController extends $AsyncNotifier<SavedAwgSets> {
  FutureOr<SavedAwgSets> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<SavedAwgSets>, SavedAwgSets>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<SavedAwgSets>, SavedAwgSets>,
              AsyncValue<SavedAwgSets>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
