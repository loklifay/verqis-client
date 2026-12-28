// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'xdrive_grant_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// A seam, so a test asks no Google.

@ProviderFor(googleDriveAuth)
final googleDriveAuthProvider = GoogleDriveAuthProvider._();

/// A seam, so a test asks no Google.

final class GoogleDriveAuthProvider
    extends
        $FunctionalProvider<GoogleDriveAuth, GoogleDriveAuth, GoogleDriveAuth>
    with $Provider<GoogleDriveAuth> {
  /// A seam, so a test asks no Google.
  GoogleDriveAuthProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'googleDriveAuthProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$googleDriveAuthHash();

  @$internal
  @override
  $ProviderElement<GoogleDriveAuth> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  GoogleDriveAuth create(Ref ref) {
    return googleDriveAuth(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(GoogleDriveAuth value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<GoogleDriveAuth>(value),
    );
  }
}

String _$googleDriveAuthHash() => r'2639aea93d86b86c5b624348633a615d1ed9b742';

/// The device flow from the owner's client to a folder of its own. A newer
/// [start], [cancel] or the sheet going away ends the wait of an older one.

@ProviderFor(XdriveGrantController)
final xdriveGrantControllerProvider = XdriveGrantControllerProvider._();

/// The device flow from the owner's client to a folder of its own. A newer
/// [start], [cancel] or the sheet going away ends the wait of an older one.
final class XdriveGrantControllerProvider
    extends $NotifierProvider<XdriveGrantController, XdriveGrantState> {
  /// The device flow from the owner's client to a folder of its own. A newer
  /// [start], [cancel] or the sheet going away ends the wait of an older one.
  XdriveGrantControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'xdriveGrantControllerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$xdriveGrantControllerHash();

  @$internal
  @override
  XdriveGrantController create() => XdriveGrantController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(XdriveGrantState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<XdriveGrantState>(value),
    );
  }
}

String _$xdriveGrantControllerHash() =>
    r'4854e0e19b8bcbedeaa5a13517a67c87f4712ff3';

/// The device flow from the owner's client to a folder of its own. A newer
/// [start], [cancel] or the sheet going away ends the wait of an older one.

abstract class _$XdriveGrantController extends $Notifier<XdriveGrantState> {
  XdriveGrantState build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<XdriveGrantState, XdriveGrantState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<XdriveGrantState, XdriveGrantState>,
              XdriveGrantState,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
