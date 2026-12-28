// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'selector_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The server picked by hand in each manual selector on this device.

@ProviderFor(SelectorChoices)
final selectorChoicesProvider = SelectorChoicesProvider._();

/// The server picked by hand in each manual selector on this device.
final class SelectorChoicesProvider
    extends $NotifierProvider<SelectorChoices, Map<String, String>> {
  /// The server picked by hand in each manual selector on this device.
  SelectorChoicesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'selectorChoicesProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$selectorChoicesHash();

  @$internal
  @override
  SelectorChoices create() => SelectorChoices();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Map<String, String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Map<String, String>>(value),
    );
  }
}

String _$selectorChoicesHash() => r'a51533edd0987e23a0fece871755283a6df04bdc';

/// The server picked by hand in each manual selector on this device.

abstract class _$SelectorChoices extends $Notifier<Map<String, String>> {
  Map<String, String> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Map<String, String>, Map<String, String>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Map<String, String>, Map<String, String>>,
              Map<String, String>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
