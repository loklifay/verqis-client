// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'server_list_look_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(ServerListLookController)
final serverListLookControllerProvider = ServerListLookControllerProvider._();

final class ServerListLookControllerProvider
    extends $NotifierProvider<ServerListLookController, ServerListLook> {
  ServerListLookControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'serverListLookControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$serverListLookControllerHash();

  @$internal
  @override
  ServerListLookController create() => ServerListLookController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ServerListLook value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ServerListLook>(value),
    );
  }
}

String _$serverListLookControllerHash() =>
    r'b03d519987969208b91fb11a0482c44d990821c8';

abstract class _$ServerListLookController extends $Notifier<ServerListLook> {
  ServerListLook build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<ServerListLook, ServerListLook>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<ServerListLook, ServerListLook>,
              ServerListLook,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The folders open in place on the server list. A removed folder stays in the
/// set harmlessly until it is toggled.

@ProviderFor(OpenFoldersController)
final openFoldersControllerProvider = OpenFoldersControllerProvider._();

/// The folders open in place on the server list. A removed folder stays in the
/// set harmlessly until it is toggled.
final class OpenFoldersControllerProvider
    extends $NotifierProvider<OpenFoldersController, Set<String>> {
  /// The folders open in place on the server list. A removed folder stays in the
  /// set harmlessly until it is toggled.
  OpenFoldersControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'openFoldersControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$openFoldersControllerHash();

  @$internal
  @override
  OpenFoldersController create() => OpenFoldersController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Set<String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Set<String>>(value),
    );
  }
}

String _$openFoldersControllerHash() =>
    r'9639f3981bb01c9a820d0c160b0e49009baac877';

/// The folders open in place on the server list. A removed folder stays in the
/// set harmlessly until it is toggled.

abstract class _$OpenFoldersController extends $Notifier<Set<String>> {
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

/// The folder a press on «Favorites» opens, null for every group's. A
/// removed folder is forgotten by whoever finds it gone.

@ProviderFor(FavoritesFolderController)
final favoritesFolderControllerProvider = FavoritesFolderControllerProvider._();

/// The folder a press on «Favorites» opens, null for every group's. A
/// removed folder is forgotten by whoever finds it gone.
final class FavoritesFolderControllerProvider
    extends $NotifierProvider<FavoritesFolderController, String?> {
  /// The folder a press on «Favorites» opens, null for every group's. A
  /// removed folder is forgotten by whoever finds it gone.
  FavoritesFolderControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'favoritesFolderControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$favoritesFolderControllerHash();

  @$internal
  @override
  FavoritesFolderController create() => FavoritesFolderController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(String? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<String?>(value),
    );
  }
}

String _$favoritesFolderControllerHash() =>
    r'6cec7010f8984fd2651c2c17e2bc6e82aaf1c14c';

/// The folder a press on «Favorites» opens, null for every group's. A
/// removed folder is forgotten by whoever finds it gone.

abstract class _$FavoritesFolderController extends $Notifier<String?> {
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
