// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'webdav_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(webDavClient)
final webDavClientProvider = WebDavClientProvider._();

final class WebDavClientProvider
    extends $FunctionalProvider<WebDavClient, WebDavClient, WebDavClient>
    with $Provider<WebDavClient> {
  WebDavClientProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'webDavClientProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$webDavClientHash();

  @$internal
  @override
  $ProviderElement<WebDavClient> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  WebDavClient create(Ref ref) {
    return webDavClient(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(WebDavClient value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<WebDavClient>(value),
    );
  }
}

String _$webDavClientHash() => r'd7286eb8440f08b72b1496d06f568f9816e780cc';

/// Null while none is connected.

@ProviderFor(WebDavAccountController)
final webDavAccountControllerProvider = WebDavAccountControllerProvider._();

/// Null while none is connected.
final class WebDavAccountControllerProvider
    extends $AsyncNotifierProvider<WebDavAccountController, WebDavAccount?> {
  /// Null while none is connected.
  WebDavAccountControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'webDavAccountControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$webDavAccountControllerHash();

  @$internal
  @override
  WebDavAccountController create() => WebDavAccountController();
}

String _$webDavAccountControllerHash() =>
    r'82934b2a54b78adb44579f7ab72b45bce6865ebb';

/// Null while none is connected.

abstract class _$WebDavAccountController
    extends $AsyncNotifier<WebDavAccount?> {
  FutureOr<WebDavAccount?> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<WebDavAccount?>, WebDavAccount?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<WebDavAccount?>, WebDavAccount?>,
              AsyncValue<WebDavAccount?>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Asked each time the screen opens: another device may have uploaded since.
/// Null without storage. A failure is kept, or it would be retried unseen.

@ProviderFor(webDavLastUpload)
final webDavLastUploadProvider = WebDavLastUploadProvider._();

/// Asked each time the screen opens: another device may have uploaded since.
/// Null without storage. A failure is kept, or it would be retried unseen.

final class WebDavLastUploadProvider
    extends
        $FunctionalProvider<
          AsyncValue<Result<DateTime?>?>,
          Result<DateTime?>?,
          FutureOr<Result<DateTime?>?>
        >
    with
        $FutureModifier<Result<DateTime?>?>,
        $FutureProvider<Result<DateTime?>?> {
  /// Asked each time the screen opens: another device may have uploaded since.
  /// Null without storage. A failure is kept, or it would be retried unseen.
  WebDavLastUploadProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'webDavLastUploadProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$webDavLastUploadHash();

  @$internal
  @override
  $FutureProviderElement<Result<DateTime?>?> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<Result<DateTime?>?> create(Ref ref) {
    return webDavLastUpload(ref);
  }
}

String _$webDavLastUploadHash() => r'80ceb7c737c44c834fe5c19d22af070b889e233a';
