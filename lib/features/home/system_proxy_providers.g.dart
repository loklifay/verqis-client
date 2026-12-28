// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'system_proxy_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// WinINet exists on Windows only.

@ProviderFor(systemProxySupported)
final systemProxySupportedProvider = SystemProxySupportedProvider._();

/// WinINet exists on Windows only.

final class SystemProxySupportedProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// WinINet exists on Windows only.
  SystemProxySupportedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'systemProxySupportedProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$systemProxySupportedHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return systemProxySupported(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$systemProxySupportedHash() =>
    r'21b6c6ad7f3cac61f01a55232ae86ee0c48f7bfd';

@ProviderFor(systemProxyCheck)
final systemProxyCheckProvider = SystemProxyCheckProvider._();

final class SystemProxyCheckProvider
    extends
        $FunctionalProvider<
          SystemProxyCheck,
          SystemProxyCheck,
          SystemProxyCheck
        >
    with $Provider<SystemProxyCheck> {
  SystemProxyCheckProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'systemProxyCheckProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$systemProxyCheckHash();

  @$internal
  @override
  $ProviderElement<SystemProxyCheck> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  SystemProxyCheck create(Ref ref) {
    return systemProxyCheck(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SystemProxyCheck value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SystemProxyCheck>(value),
    );
  }
}

String _$systemProxyCheckHash() => r'7c1d31cc76a6139d2e49946f0c9b6cc108c0628f';

/// Nothing announces a change of the setting, so it is read again when the
/// window comes back and whenever the session changes state.

@ProviderFor(systemProxy)
final systemProxyProvider = SystemProxyProvider._();

/// Nothing announces a change of the setting, so it is read again when the
/// window comes back and whenever the session changes state.

final class SystemProxyProvider
    extends
        $FunctionalProvider<
          AsyncValue<SystemProxyFinding>,
          SystemProxyFinding,
          FutureOr<SystemProxyFinding>
        >
    with
        $FutureModifier<SystemProxyFinding>,
        $FutureProvider<SystemProxyFinding> {
  /// Nothing announces a change of the setting, so it is read again when the
  /// window comes back and whenever the session changes state.
  SystemProxyProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'systemProxyProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$systemProxyHash();

  @$internal
  @override
  $FutureProviderElement<SystemProxyFinding> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<SystemProxyFinding> create(Ref ref) {
    return systemProxy(ref);
  }
}

String _$systemProxyHash() => r'40084456f5b9488359f4178e15c184ac728dca4a';
