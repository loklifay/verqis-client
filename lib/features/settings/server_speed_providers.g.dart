// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'server_speed_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Wired at the composition root only: a widget test must not dial a server.

@ProviderFor(serverSpeedSources)
final serverSpeedSourcesProvider = ServerSpeedSourcesProvider._();

/// Wired at the composition root only: a widget test must not dial a server.

final class ServerSpeedSourcesProvider
    extends
        $FunctionalProvider<
          ServerSpeedSources?,
          ServerSpeedSources?,
          ServerSpeedSources?
        >
    with $Provider<ServerSpeedSources?> {
  /// Wired at the composition root only: a widget test must not dial a server.
  ServerSpeedSourcesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'serverSpeedSourcesProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$serverSpeedSourcesHash();

  @$internal
  @override
  $ProviderElement<ServerSpeedSources?> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  ServerSpeedSources? create(Ref ref) {
    return serverSpeedSources(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ServerSpeedSources? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ServerSpeedSources?>(value),
    );
  }
}

String _$serverSpeedSourcesHash() =>
    r'afe7ba728472cc30f6b95794f97638847084679a';

@ProviderFor(ServerSpeedController)
final serverSpeedControllerProvider = ServerSpeedControllerProvider._();

final class ServerSpeedControllerProvider
    extends $NotifierProvider<ServerSpeedController, ServerSpeedRun?> {
  ServerSpeedControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'serverSpeedControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$serverSpeedControllerHash();

  @$internal
  @override
  ServerSpeedController create() => ServerSpeedController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ServerSpeedRun? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ServerSpeedRun?>(value),
    );
  }
}

String _$serverSpeedControllerHash() =>
    r'46f68e7c092830f614a25a32d3d8c0e6a7af9cf9';

abstract class _$ServerSpeedController extends $Notifier<ServerSpeedRun?> {
  ServerSpeedRun? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<ServerSpeedRun?, ServerSpeedRun?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<ServerSpeedRun?, ServerSpeedRun?>,
              ServerSpeedRun?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
