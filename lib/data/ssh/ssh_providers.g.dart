// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'ssh_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The preference is read as each connection opens, the jump host's included.

@ProviderFor(sshConnect)
final sshConnectProvider = SshConnectProvider._();

/// The preference is read as each connection opens, the jump host's included.

final class SshConnectProvider
    extends $FunctionalProvider<SshConnect, SshConnect, SshConnect>
    with $Provider<SshConnect> {
  /// The preference is read as each connection opens, the jump host's included.
  SshConnectProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sshConnectProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sshConnectHash();

  @$internal
  @override
  $ProviderElement<SshConnect> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  SshConnect create(Ref ref) {
    return sshConnect(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SshConnect value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SshConnect>(value),
    );
  }
}

String _$sshConnectHash() => r'f3d140566757bd9944677e4805c4f98d03d5bf62';

/// Overridden with a zero idle where a test cannot leave a timer behind.

@ProviderFor(sshSessionPool)
final sshSessionPoolProvider = SshSessionPoolProvider._();

/// Overridden with a zero idle where a test cannot leave a timer behind.

final class SshSessionPoolProvider
    extends $FunctionalProvider<SshSessionPool, SshSessionPool, SshSessionPool>
    with $Provider<SshSessionPool> {
  /// Overridden with a zero idle where a test cannot leave a timer behind.
  SshSessionPoolProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sshSessionPoolProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sshSessionPoolHash();

  @$internal
  @override
  $ProviderElement<SshSessionPool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  SshSessionPool create(Ref ref) {
    return sshSessionPool(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SshSessionPool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SshSessionPool>(value),
    );
  }
}

String _$sshSessionPoolHash() => r'26d27c5f17b720e75d3c9cf8634f25f0f0ecf392';

@ProviderFor(sshChangePassword)
final sshChangePasswordProvider = SshChangePasswordProvider._();

final class SshChangePasswordProvider
    extends
        $FunctionalProvider<
          SshChangePassword,
          SshChangePassword,
          SshChangePassword
        >
    with $Provider<SshChangePassword> {
  SshChangePasswordProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sshChangePasswordProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sshChangePasswordHash();

  @$internal
  @override
  $ProviderElement<SshChangePassword> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  SshChangePassword create(Ref ref) {
    return sshChangePassword(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SshChangePassword value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SshChangePassword>(value),
    );
  }
}

String _$sshChangePasswordHash() => r'ccb62e94fd266d19a0a74e142709b57c303e7d33';
