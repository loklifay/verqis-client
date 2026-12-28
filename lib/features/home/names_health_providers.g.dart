// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'names_health_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The resolver of the running session, watched while nobody looks: the
/// diagnostics hub shows it and the snapshot counts its episodes.

@ProviderFor(NamesHealth)
final namesHealthProvider = NamesHealthProvider._();

/// The resolver of the running session, watched while nobody looks: the
/// diagnostics hub shows it and the snapshot counts its episodes.
final class NamesHealthProvider
    extends $NotifierProvider<NamesHealth, NamesWatch> {
  /// The resolver of the running session, watched while nobody looks: the
  /// diagnostics hub shows it and the snapshot counts its episodes.
  NamesHealthProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'namesHealthProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$namesHealthHash();

  @$internal
  @override
  NamesHealth create() => NamesHealth();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(NamesWatch value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<NamesWatch>(value),
    );
  }
}

String _$namesHealthHash() => r'6b08ab79877da8155268db685187a5b851461d93';

/// The resolver of the running session, watched while nobody looks: the
/// diagnostics hub shows it and the snapshot counts its episodes.

abstract class _$NamesHealth extends $Notifier<NamesWatch> {
  NamesWatch build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<NamesWatch, NamesWatch>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<NamesWatch, NamesWatch>,
              NamesWatch,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
