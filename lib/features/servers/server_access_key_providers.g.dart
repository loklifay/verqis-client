// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'server_access_key_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(ServerAccessKeyController)
final serverAccessKeyControllerProvider = ServerAccessKeyControllerProvider._();

final class ServerAccessKeyControllerProvider
    extends $AsyncNotifierProvider<ServerAccessKeyController, void> {
  ServerAccessKeyControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'serverAccessKeyControllerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$serverAccessKeyControllerHash();

  @$internal
  @override
  ServerAccessKeyController create() => ServerAccessKeyController();
}

String _$serverAccessKeyControllerHash() =>
    r'0360f317cf600a089e242c484ba9c5a175e700d5';

abstract class _$ServerAccessKeyController extends $AsyncNotifier<void> {
  FutureOr<void> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<void>, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<void>, void>,
              AsyncValue<void>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
