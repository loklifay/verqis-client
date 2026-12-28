// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'mcp_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The server is the console binary, shipped beside the desktop service.

@ProviderFor(mcpSupported)
final mcpSupportedProvider = McpSupportedProvider._();

/// The server is the console binary, shipped beside the desktop service.

final class McpSupportedProvider extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// The server is the console binary, shipped beside the desktop service.
  McpSupportedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'mcpSupportedProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$mcpSupportedHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return mcpSupported(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$mcpSupportedHash() => r'f8e860e2b900f07777bb344fa630bdeba9379155';

@ProviderFor(McpAccessController)
final mcpAccessControllerProvider = McpAccessControllerProvider._();

final class McpAccessControllerProvider
    extends $AsyncNotifierProvider<McpAccessController, McpAccess> {
  McpAccessControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'mcpAccessControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$mcpAccessControllerHash();

  @$internal
  @override
  McpAccessController create() => McpAccessController();
}

String _$mcpAccessControllerHash() =>
    r'74de29183f486bc26e6c10bba2cc3a99e380ae44';

abstract class _$McpAccessController extends $AsyncNotifier<McpAccess> {
  FutureOr<McpAccess> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<McpAccess>, McpAccess>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<McpAccess>, McpAccess>,
              AsyncValue<McpAccess>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
