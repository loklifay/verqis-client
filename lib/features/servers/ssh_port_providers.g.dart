// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'ssh_port_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(SshPortController)
final sshPortControllerProvider = SshPortControllerProvider._();

final class SshPortControllerProvider
    extends $AsyncNotifierProvider<SshPortController, void> {
  SshPortControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sshPortControllerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sshPortControllerHash();

  @$internal
  @override
  SshPortController create() => SshPortController();
}

String _$sshPortControllerHash() => r'fa17e5d386444eb5444849bfccd247c649fac55d';

abstract class _$SshPortController extends $AsyncNotifier<void> {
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
