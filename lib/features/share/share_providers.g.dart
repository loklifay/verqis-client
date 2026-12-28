// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'share_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// An unreadable store only hides the reshare buttons, never revoking.

@ProviderFor(IssuedConfigsController)
final issuedConfigsControllerProvider = IssuedConfigsControllerProvider._();

/// An unreadable store only hides the reshare buttons, never revoking.
final class IssuedConfigsControllerProvider
    extends $AsyncNotifierProvider<IssuedConfigsController, IssuedConfigs> {
  /// An unreadable store only hides the reshare buttons, never revoking.
  IssuedConfigsControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'issuedConfigsControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$issuedConfigsControllerHash();

  @$internal
  @override
  IssuedConfigsController create() => IssuedConfigsController();
}

String _$issuedConfigsControllerHash() =>
    r'68e36003e817d8e8131bcd559956b2fe38a2758b';

/// An unreadable store only hides the reshare buttons, never revoking.

abstract class _$IssuedConfigsController extends $AsyncNotifier<IssuedConfigs> {
  FutureOr<IssuedConfigs> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<IssuedConfigs>, IssuedConfigs>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<IssuedConfigs>, IssuedConfigs>,
              AsyncValue<IssuedConfigs>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// An unreadable store only skips the reminder, never blocks handing a config
/// over.

@ProviderFor(StaleAccessesController)
final staleAccessesControllerProvider = StaleAccessesControllerProvider._();

/// An unreadable store only skips the reminder, never blocks handing a config
/// over.
final class StaleAccessesControllerProvider
    extends $AsyncNotifierProvider<StaleAccessesController, StaleAccesses> {
  /// An unreadable store only skips the reminder, never blocks handing a config
  /// over.
  StaleAccessesControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'staleAccessesControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$staleAccessesControllerHash();

  @$internal
  @override
  StaleAccessesController create() => StaleAccessesController();
}

String _$staleAccessesControllerHash() =>
    r'acccf7bc1d80c05100bf02d80e58ccc1b3a2223d';

/// An unreadable store only skips the reminder, never blocks handing a config
/// over.

abstract class _$StaleAccessesController extends $AsyncNotifier<StaleAccesses> {
  FutureOr<StaleAccesses> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<StaleAccesses>, StaleAccesses>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<StaleAccesses>, StaleAccesses>,
              AsyncValue<StaleAccesses>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Kept out of the screen: issuing is a server write a rebuild must not repeat.

@ProviderFor(ShareController)
final shareControllerProvider = ShareControllerProvider._();

/// Kept out of the screen: issuing is a server write a rebuild must not repeat.
final class ShareControllerProvider
    extends $AsyncNotifierProvider<ShareController, SharePayload?> {
  /// Kept out of the screen: issuing is a server write a rebuild must not repeat.
  ShareControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'shareControllerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$shareControllerHash();

  @$internal
  @override
  ShareController create() => ShareController();
}

String _$shareControllerHash() => r'b647dc01cae6a3c50c58986206b97fd74a44ba6b';

/// Kept out of the screen: issuing is a server write a rebuild must not repeat.

abstract class _$ShareController extends $AsyncNotifier<SharePayload?> {
  FutureOr<SharePayload?> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<SharePayload?>, SharePayload?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<SharePayload?>, SharePayload?>,
              AsyncValue<SharePayload?>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
