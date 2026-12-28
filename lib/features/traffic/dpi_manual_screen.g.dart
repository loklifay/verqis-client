// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'dpi_manual_screen.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Whether the document was typed over and not applied. It lives with the
/// screen.

@ProviderFor(DpiDocumentDrafted)
final dpiDocumentDraftedProvider = DpiDocumentDraftedProvider._();

/// Whether the document was typed over and not applied. It lives with the
/// screen.
final class DpiDocumentDraftedProvider
    extends $NotifierProvider<DpiDocumentDrafted, bool> {
  /// Whether the document was typed over and not applied. It lives with the
  /// screen.
  DpiDocumentDraftedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dpiDocumentDraftedProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dpiDocumentDraftedHash();

  @$internal
  @override
  DpiDocumentDrafted create() => DpiDocumentDrafted();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$dpiDocumentDraftedHash() =>
    r'6ffe20a9294d716ea98c8643ad368c16e3fc7610';

/// Whether the document was typed over and not applied. It lives with the
/// screen.

abstract class _$DpiDocumentDrafted extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
