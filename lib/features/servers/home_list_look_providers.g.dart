// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'home_list_look_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(HomeListLookController)
final homeListLookControllerProvider = HomeListLookControllerProvider._();

final class HomeListLookControllerProvider
    extends $NotifierProvider<HomeListLookController, HomeListLook> {
  HomeListLookControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'homeListLookControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$homeListLookControllerHash();

  @$internal
  @override
  HomeListLookController create() => HomeListLookController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(HomeListLook value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<HomeListLook>(value),
    );
  }
}

String _$homeListLookControllerHash() =>
    r'f6d299cdaeb3a824d2e3ef556302b6b7de54ede6';

abstract class _$HomeListLookController extends $Notifier<HomeListLook> {
  HomeListLook build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<HomeListLook, HomeListLook>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<HomeListLook, HomeListLook>,
              HomeListLook,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The folders the dropdown last stood with open, for
/// [HomeListFolders.remembered]. A folder that is gone stays harmlessly.

@ProviderFor(HomeListOpenFoldersController)
final homeListOpenFoldersControllerProvider =
    HomeListOpenFoldersControllerProvider._();

/// The folders the dropdown last stood with open, for
/// [HomeListFolders.remembered]. A folder that is gone stays harmlessly.
final class HomeListOpenFoldersControllerProvider
    extends $NotifierProvider<HomeListOpenFoldersController, Set<String>> {
  /// The folders the dropdown last stood with open, for
  /// [HomeListFolders.remembered]. A folder that is gone stays harmlessly.
  HomeListOpenFoldersControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'homeListOpenFoldersControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$homeListOpenFoldersControllerHash();

  @$internal
  @override
  HomeListOpenFoldersController create() => HomeListOpenFoldersController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Set<String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Set<String>>(value),
    );
  }
}

String _$homeListOpenFoldersControllerHash() =>
    r'7a746043c5220f1530ad3c06d4aa6cc5344fbf5e';

/// The folders the dropdown last stood with open, for
/// [HomeListFolders.remembered]. A folder that is gone stays harmlessly.

abstract class _$HomeListOpenFoldersController extends $Notifier<Set<String>> {
  Set<String> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Set<String>, Set<String>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Set<String>, Set<String>>,
              Set<String>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
