// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'setup_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(SetupController)
final setupControllerProvider = SetupControllerProvider._();

final class SetupControllerProvider
    extends $NotifierProvider<SetupController, SetupDraft> {
  SetupControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'setupControllerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$setupControllerHash();

  @$internal
  @override
  SetupController create() => SetupController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SetupDraft value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SetupDraft>(value),
    );
  }
}

String _$setupControllerHash() => r'04433859f95362219830d6b67eac670b431e815f';

abstract class _$SetupController extends $Notifier<SetupDraft> {
  SetupDraft build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<SetupDraft, SetupDraft>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<SetupDraft, SetupDraft>,
              SetupDraft,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The wizard always creates a new entry, so this keeps a machine from being
/// listed twice.

@ProviderFor(serverAlreadyExists)
final serverAlreadyExistsProvider = ServerAlreadyExistsFamily._();

/// The wizard always creates a new entry, so this keeps a machine from being
/// listed twice.

final class ServerAlreadyExistsProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// The wizard always creates a new entry, so this keeps a machine from being
  /// listed twice.
  ServerAlreadyExistsProvider._({
    required ServerAlreadyExistsFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'serverAlreadyExistsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$serverAlreadyExistsHash();

  @override
  String toString() {
    return r'serverAlreadyExistsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    final argument = this.argument as String;
    return serverAlreadyExists(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ServerAlreadyExistsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$serverAlreadyExistsHash() =>
    r'b392ae270c5887ae9bcf4728416e1b886f0c21dc';

/// The wizard always creates a new entry, so this keeps a machine from being
/// listed twice.

final class ServerAlreadyExistsFamily extends $Family
    with $FunctionalFamilyOverride<bool, String> {
  ServerAlreadyExistsFamily._()
    : super(
        retry: null,
        name: r'serverAlreadyExistsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The wizard always creates a new entry, so this keeps a machine from being
  /// listed twice.

  ServerAlreadyExistsProvider call(String hostName) =>
      ServerAlreadyExistsProvider._(argument: hostName, from: this);

  @override
  String toString() => r'serverAlreadyExistsProvider';
}

/// The key this client saw the first time it reached [hostName], or null when
/// the machine has not been visited yet.

@ProviderFor(hostFingerprint)
final hostFingerprintProvider = HostFingerprintFamily._();

/// The key this client saw the first time it reached [hostName], or null when
/// the machine has not been visited yet.

final class HostFingerprintProvider
    extends $FunctionalProvider<AsyncValue<String?>, String?, FutureOr<String?>>
    with $FutureModifier<String?>, $FutureProvider<String?> {
  /// The key this client saw the first time it reached [hostName], or null when
  /// the machine has not been visited yet.
  HostFingerprintProvider._({
    required HostFingerprintFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'hostFingerprintProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$hostFingerprintHash();

  @override
  String toString() {
    return r'hostFingerprintProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<String?> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<String?> create(Ref ref) {
    final argument = this.argument as String;
    return hostFingerprint(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is HostFingerprintProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$hostFingerprintHash() => r'32a36cca563b720765bdf76bca52934c60246017';

/// The key this client saw the first time it reached [hostName], or null when
/// the machine has not been visited yet.

final class HostFingerprintFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<String?>, String> {
  HostFingerprintFamily._()
    : super(
        retry: null,
        name: r'hostFingerprintProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The key this client saw the first time it reached [hostName], or null when
  /// the machine has not been visited yet.

  HostFingerprintProvider call(String hostName) =>
      HostFingerprintProvider._(argument: hostName, from: this);

  @override
  String toString() => r'hostFingerprintProvider';
}

/// What the server prints during the running installation, kept apart from
/// [InstallController] so that a chunk rebuilds only the panel.

@ProviderFor(installOutput)
final installOutputProvider = InstallOutputProvider._();

/// What the server prints during the running installation, kept apart from
/// [InstallController] so that a chunk rebuilds only the panel.

final class InstallOutputProvider
    extends $FunctionalProvider<InstallOutput, InstallOutput, InstallOutput>
    with $Provider<InstallOutput> {
  /// What the server prints during the running installation, kept apart from
  /// [InstallController] so that a chunk rebuilds only the panel.
  InstallOutputProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'installOutputProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$installOutputHash();

  @$internal
  @override
  $ProviderElement<InstallOutput> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  InstallOutput create(Ref ref) {
    return installOutput(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(InstallOutput value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<InstallOutput>(value),
    );
  }
}

String _$installOutputHash() => r'85182c6258e7cc337e17305272f89edc72a87a68';

/// Held by the application: an installation takes minutes, and leaving the
/// screen must not take the SSH session with it. One at a time.

@ProviderFor(InstallController)
final installControllerProvider = InstallControllerProvider._();

/// Held by the application: an installation takes minutes, and leaving the
/// screen must not take the SSH session with it. One at a time.
final class InstallControllerProvider
    extends $NotifierProvider<InstallController, InstallActivity> {
  /// Held by the application: an installation takes minutes, and leaving the
  /// screen must not take the SSH session with it. One at a time.
  InstallControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'installControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$installControllerHash();

  @$internal
  @override
  InstallController create() => InstallController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(InstallActivity value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<InstallActivity>(value),
    );
  }
}

String _$installControllerHash() => r'6313a272eb1987a7d3833f04d027dbbda511d3c2';

/// Held by the application: an installation takes minutes, and leaving the
/// screen must not take the SSH session with it. One at a time.

abstract class _$InstallController extends $Notifier<InstallActivity> {
  InstallActivity build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<InstallActivity, InstallActivity>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<InstallActivity, InstallActivity>,
              InstallActivity,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
