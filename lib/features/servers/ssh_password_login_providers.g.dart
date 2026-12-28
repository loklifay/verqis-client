// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'ssh_password_login_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Asked of the machine each time: sshd's own configuration is the truth, and
/// an edit made there by hand never disagrees with a flag kept here.

@ProviderFor(sshPasswordLogin)
final sshPasswordLoginProvider = SshPasswordLoginFamily._();

/// Asked of the machine each time: sshd's own configuration is the truth, and
/// an edit made there by hand never disagrees with a flag kept here.

final class SshPasswordLoginProvider
    extends
        $FunctionalProvider<
          AsyncValue<SshPasswordLogin>,
          SshPasswordLogin,
          FutureOr<SshPasswordLogin>
        >
    with $FutureModifier<SshPasswordLogin>, $FutureProvider<SshPasswordLogin> {
  /// Asked of the machine each time: sshd's own configuration is the truth, and
  /// an edit made there by hand never disagrees with a flag kept here.
  SshPasswordLoginProvider._({
    required SshPasswordLoginFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'sshPasswordLoginProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$sshPasswordLoginHash();

  @override
  String toString() {
    return r'sshPasswordLoginProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<SshPasswordLogin> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<SshPasswordLogin> create(Ref ref) {
    final argument = this.argument as String;
    return sshPasswordLogin(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is SshPasswordLoginProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$sshPasswordLoginHash() => r'29b17fd2a25dd039c692c050015f01caaefee414';

/// Asked of the machine each time: sshd's own configuration is the truth, and
/// an edit made there by hand never disagrees with a flag kept here.

final class SshPasswordLoginFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<SshPasswordLogin>, String> {
  SshPasswordLoginFamily._()
    : super(
        retry: null,
        name: r'sshPasswordLoginProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Asked of the machine each time: sshd's own configuration is the truth, and
  /// an edit made there by hand never disagrees with a flag kept here.

  SshPasswordLoginProvider call(String serverId) =>
      SshPasswordLoginProvider._(argument: serverId, from: this);

  @override
  String toString() => r'sshPasswordLoginProvider';
}

@ProviderFor(SshPasswordLoginController)
final sshPasswordLoginControllerProvider =
    SshPasswordLoginControllerProvider._();

final class SshPasswordLoginControllerProvider
    extends $AsyncNotifierProvider<SshPasswordLoginController, void> {
  SshPasswordLoginControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sshPasswordLoginControllerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sshPasswordLoginControllerHash();

  @$internal
  @override
  SshPasswordLoginController create() => SshPasswordLoginController();
}

String _$sshPasswordLoginControllerHash() =>
    r'53085d79397983ba6514a2ca3164b8fccce5e8fc';

abstract class _$SshPasswordLoginController extends $AsyncNotifier<void> {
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
