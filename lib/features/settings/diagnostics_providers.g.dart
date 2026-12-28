// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'diagnostics_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Collected when watched and dropped with the screen: a snapshot is a button
/// press, never background work.

@ProviderFor(diagnosticsSnapshot)
final diagnosticsSnapshotProvider = DiagnosticsSnapshotProvider._();

/// Collected when watched and dropped with the screen: a snapshot is a button
/// press, never background work.

final class DiagnosticsSnapshotProvider
    extends
        $FunctionalProvider<
          AsyncValue<DiagnosticsSnapshot>,
          DiagnosticsSnapshot,
          FutureOr<DiagnosticsSnapshot>
        >
    with
        $FutureModifier<DiagnosticsSnapshot>,
        $FutureProvider<DiagnosticsSnapshot> {
  /// Collected when watched and dropped with the screen: a snapshot is a button
  /// press, never background work.
  DiagnosticsSnapshotProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'diagnosticsSnapshotProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$diagnosticsSnapshotHash();

  @$internal
  @override
  $FutureProviderElement<DiagnosticsSnapshot> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<DiagnosticsSnapshot> create(Ref ref) {
    return diagnosticsSnapshot(ref);
  }
}

String _$diagnosticsSnapshotHash() =>
    r'734c179aaa0e71afc55c39b7f3f9469afa6815c8';

/// Setup runs started by hand on Windows, null on a host whose installer
/// leaves no such logs.

@ProviderFor(manualInstalls)
final manualInstallsProvider = ManualInstallsProvider._();

/// Setup runs started by hand on Windows, null on a host whose installer
/// leaves no such logs.

final class ManualInstallsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<InstallRun>?>,
          List<InstallRun>?,
          FutureOr<List<InstallRun>?>
        >
    with
        $FutureModifier<List<InstallRun>?>,
        $FutureProvider<List<InstallRun>?> {
  /// Setup runs started by hand on Windows, null on a host whose installer
  /// leaves no such logs.
  ManualInstallsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'manualInstallsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$manualInstallsHash();

  @$internal
  @override
  $FutureProviderElement<List<InstallRun>?> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<InstallRun>?> create(Ref ref) {
    return manualInstalls(ref);
  }
}

String _$manualInstallsHash() => r'ce2a0847beb63ee3d4ea55f58d6502d6f9a48a91';

/// The key an outgoing snapshot is sealed to, overridden by tests with a pair.

@ProviderFor(diagnosticsRecipient)
final diagnosticsRecipientProvider = DiagnosticsRecipientProvider._();

/// The key an outgoing snapshot is sealed to, overridden by tests with a pair.

final class DiagnosticsRecipientProvider
    extends $FunctionalProvider<List<int>, List<int>, List<int>>
    with $Provider<List<int>> {
  /// The key an outgoing snapshot is sealed to, overridden by tests with a pair.
  DiagnosticsRecipientProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'diagnosticsRecipientProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$diagnosticsRecipientHash();

  @$internal
  @override
  $ProviderElement<List<int>> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  List<int> create(Ref ref) {
    return diagnosticsRecipient(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<int> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<int>>(value),
    );
  }
}

String _$diagnosticsRecipientHash() =>
    r'f45e774754a6155bfa2fb99944632a4c3c498808';

/// Sealed for a file or a share. The screen and the copy keep the clear text.
/// The envelope before stays readable while the next is sealed, so it comes
/// with the snapshot it holds.

@ProviderFor(sealedDiagnostics)
final sealedDiagnosticsProvider = SealedDiagnosticsProvider._();

/// Sealed for a file or a share. The screen and the copy keep the clear text.
/// The envelope before stays readable while the next is sealed, so it comes
/// with the snapshot it holds.

final class SealedDiagnosticsProvider
    extends
        $FunctionalProvider<
          AsyncValue<({String envelope, DiagnosticsSnapshot of})>,
          ({String envelope, DiagnosticsSnapshot of}),
          FutureOr<({String envelope, DiagnosticsSnapshot of})>
        >
    with
        $FutureModifier<({String envelope, DiagnosticsSnapshot of})>,
        $FutureProvider<({String envelope, DiagnosticsSnapshot of})> {
  /// Sealed for a file or a share. The screen and the copy keep the clear text.
  /// The envelope before stays readable while the next is sealed, so it comes
  /// with the snapshot it holds.
  SealedDiagnosticsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sealedDiagnosticsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sealedDiagnosticsHash();

  @$internal
  @override
  $FutureProviderElement<({String envelope, DiagnosticsSnapshot of})>
  $createElement($ProviderPointer pointer) => $FutureProviderElement(pointer);

  @override
  FutureOr<({String envelope, DiagnosticsSnapshot of})> create(Ref ref) {
    return sealedDiagnostics(ref);
  }
}

String _$sealedDiagnosticsHash() => r'7b72e251d357db06c9d336c08128069e245954ab';
