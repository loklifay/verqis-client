// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'section_reset_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The reset by section of the settings screen and of a `verqis://reset` link.

@ProviderFor(SectionReset)
final sectionResetProvider = SectionResetProvider._();

/// The reset by section of the settings screen and of a `verqis://reset` link.
final class SectionResetProvider extends $NotifierProvider<SectionReset, void> {
  /// The reset by section of the settings screen and of a `verqis://reset` link.
  SectionResetProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sectionResetProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sectionResetHash();

  @$internal
  @override
  SectionReset create() => SectionReset();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$sectionResetHash() => r'8e03c309ad7e390beefacf15e3557f2918485829';

/// The reset by section of the settings screen and of a `verqis://reset` link.

abstract class _$SectionReset extends $Notifier<void> {
  void build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<void, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<void, void>,
              void,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
