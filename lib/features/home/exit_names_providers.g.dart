// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'exit_names_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Wired at the composition root only: a widget test that raises a tunnel
/// must not reach out.

@ProviderFor(exitNamesProbe)
final exitNamesProbeProvider = ExitNamesProbeProvider._();

/// Wired at the composition root only: a widget test that raises a tunnel
/// must not reach out.

final class ExitNamesProbeProvider
    extends
        $FunctionalProvider<ExitNamesProbe?, ExitNamesProbe?, ExitNamesProbe?>
    with $Provider<ExitNamesProbe?> {
  /// Wired at the composition root only: a widget test that raises a tunnel
  /// must not reach out.
  ExitNamesProbeProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'exitNamesProbeProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$exitNamesProbeHash();

  @$internal
  @override
  $ProviderElement<ExitNamesProbe?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ExitNamesProbe? create(Ref ref) {
    return exitNamesProbe(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ExitNamesProbe? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ExitNamesProbe?>(value),
    );
  }
}

String _$exitNamesProbeHash() => r'df202acc3cd1726246f15e1f9381e0ff431e56da';

/// Asked once per settled XRay session: a request by host name failing twice
/// while the same one by address succeeds puts the server under
/// [namesOnDeviceFor]. A flag taken off by hand is not put back before the next.

@ProviderFor(namesAtExitCheck)
final namesAtExitCheckProvider = NamesAtExitCheckProvider._();

/// Asked once per settled XRay session: a request by host name failing twice
/// while the same one by address succeeds puts the server under
/// [namesOnDeviceFor]. A flag taken off by hand is not put back before the next.

final class NamesAtExitCheckProvider
    extends $FunctionalProvider<AsyncValue<void>, void, FutureOr<void>>
    with $FutureModifier<void>, $FutureProvider<void> {
  /// Asked once per settled XRay session: a request by host name failing twice
  /// while the same one by address succeeds puts the server under
  /// [namesOnDeviceFor]. A flag taken off by hand is not put back before the next.
  NamesAtExitCheckProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'namesAtExitCheckProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$namesAtExitCheckHash();

  @$internal
  @override
  $FutureProviderElement<void> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<void> create(Ref ref) {
    return namesAtExitCheck(ref);
  }
}

String _$namesAtExitCheckHash() => r'1840dbffa8334277ec89f5e43a45fc1eca41fac3';
