// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'third_party_notices.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The application's licence first, then components by name. Kept alive:
/// collecting the registry decompresses 1.5 MB of `NOTICES`.

@ProviderFor(licenseDocument)
final licenseDocumentProvider = LicenseDocumentProvider._();

/// The application's licence first, then components by name. Kept alive:
/// collecting the registry decompresses 1.5 MB of `NOTICES`.

final class LicenseDocumentProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<LicenseLine>>,
          List<LicenseLine>,
          FutureOr<List<LicenseLine>>
        >
    with
        $FutureModifier<List<LicenseLine>>,
        $FutureProvider<List<LicenseLine>> {
  /// The application's licence first, then components by name. Kept alive:
  /// collecting the registry decompresses 1.5 MB of `NOTICES`.
  LicenseDocumentProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'licenseDocumentProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$licenseDocumentHash();

  @$internal
  @override
  $FutureProviderElement<List<LicenseLine>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<LicenseLine>> create(Ref ref) {
    return licenseDocument(ref);
  }
}

String _$licenseDocumentHash() => r'fe05a9cb5319da160554874084bfeb107cc8b3e8';
