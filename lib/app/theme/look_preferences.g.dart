// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'look_preferences.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// What every look of the app reads its choices through, so a restored look
/// is read again by all of them at once.

@ProviderFor(LookPreferences)
final lookPreferencesProvider = LookPreferencesProvider._();

/// What every look of the app reads its choices through, so a restored look
/// is read again by all of them at once.
final class LookPreferencesProvider
    extends $NotifierProvider<LookPreferences, SharedPreferencesWithCache> {
  /// What every look of the app reads its choices through, so a restored look
  /// is read again by all of them at once.
  LookPreferencesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'lookPreferencesProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$lookPreferencesHash();

  @$internal
  @override
  LookPreferences create() => LookPreferences();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SharedPreferencesWithCache value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SharedPreferencesWithCache>(value),
    );
  }
}

String _$lookPreferencesHash() => r'ced6f4fb79332c37bb3693313790faed41ec7865';

/// What every look of the app reads its choices through, so a restored look
/// is read again by all of them at once.

abstract class _$LookPreferences extends $Notifier<SharedPreferencesWithCache> {
  SharedPreferencesWithCache build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref
            as $Ref<SharedPreferencesWithCache, SharedPreferencesWithCache>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<
                SharedPreferencesWithCache,
                SharedPreferencesWithCache
              >,
              SharedPreferencesWithCache,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
