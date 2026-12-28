// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'server_removal_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Deletes servers and groups with what hangs on them: a session riding one
/// of the servers goes down first, and the provider rule sets of the owners
/// gone go too. Kept out of [ServersController], which the session depends on.

@ProviderFor(ServerRemoval)
final serverRemovalProvider = ServerRemovalProvider._();

/// Deletes servers and groups with what hangs on them: a session riding one
/// of the servers goes down first, and the provider rule sets of the owners
/// gone go too. Kept out of [ServersController], which the session depends on.
final class ServerRemovalProvider
    extends $NotifierProvider<ServerRemoval, void> {
  /// Deletes servers and groups with what hangs on them: a session riding one
  /// of the servers goes down first, and the provider rule sets of the owners
  /// gone go too. Kept out of [ServersController], which the session depends on.
  ServerRemovalProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'serverRemovalProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$serverRemovalHash();

  @$internal
  @override
  ServerRemoval create() => ServerRemoval();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$serverRemovalHash() => r'202a5395c51baae24f377837b33daa614f9a7168';

/// Deletes servers and groups with what hangs on them: a session riding one
/// of the servers goes down first, and the provider rule sets of the owners
/// gone go too. Kept out of [ServersController], which the session depends on.

abstract class _$ServerRemoval extends $Notifier<void> {
  void build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<void, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<void, void>,
              void,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
