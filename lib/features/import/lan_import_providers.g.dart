// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'lan_import_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(lanKeyInboxOpener)
final lanKeyInboxOpenerProvider = LanKeyInboxOpenerProvider._();

final class LanKeyInboxOpenerProvider
    extends
        $FunctionalProvider<
          LanKeyInboxOpener,
          LanKeyInboxOpener,
          LanKeyInboxOpener
        >
    with $Provider<LanKeyInboxOpener> {
  LanKeyInboxOpenerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'lanKeyInboxOpenerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$lanKeyInboxOpenerHash();

  @$internal
  @override
  $ProviderElement<LanKeyInboxOpener> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  LanKeyInboxOpener create(Ref ref) {
    return lanKeyInboxOpener(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(LanKeyInboxOpener value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<LanKeyInboxOpener>(value),
    );
  }
}

String _$lanKeyInboxOpenerHash() => r'ccc14cd7968742b79dd3bcffab4181153526dc5c';

@ProviderFor(lanPageTemplate)
final lanPageTemplateProvider = LanPageTemplateProvider._();

final class LanPageTemplateProvider
    extends $FunctionalProvider<AsyncValue<String>, String, FutureOr<String>>
    with $FutureModifier<String>, $FutureProvider<String> {
  LanPageTemplateProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'lanPageTemplateProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$lanPageTemplateHash();

  @$internal
  @override
  $FutureProviderElement<String> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<String> create(Ref ref) {
    return lanPageTemplate(ref);
  }
}

String _$lanPageTemplateHash() => r'52965365b33ff81304cd920a6228bd6e9adec837';

@ProviderFor(lanAddressFinder)
final lanAddressFinderProvider = LanAddressFinderProvider._();

final class LanAddressFinderProvider
    extends
        $FunctionalProvider<
          Future<List<InternetAddress>> Function(),
          Future<List<InternetAddress>> Function(),
          Future<List<InternetAddress>> Function()
        >
    with $Provider<Future<List<InternetAddress>> Function()> {
  LanAddressFinderProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'lanAddressFinderProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$lanAddressFinderHash();

  @$internal
  @override
  $ProviderElement<Future<List<InternetAddress>> Function()> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  Future<List<InternetAddress>> Function() create(Ref ref) {
    return lanAddressFinder(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Future<List<InternetAddress>> Function() value) {
    return $ProviderOverride(
      origin: this,
      providerOverride:
          $SyncValueProvider<Future<List<InternetAddress>> Function()>(value),
    );
  }
}

String _$lanAddressFinderHash() => r'b033309003e83310af2da9f1c10de02e90c3ceae';

/// The ports a page for the phone listens on, which the desktop service keeps
/// reachable from the local network. Outlives the screen that opens them.

@ProviderFor(LanOpenPorts)
final lanOpenPortsProvider = LanOpenPortsProvider._();

/// The ports a page for the phone listens on, which the desktop service keeps
/// reachable from the local network. Outlives the screen that opens them.
final class LanOpenPortsProvider
    extends $NotifierProvider<LanOpenPorts, Set<int>> {
  /// The ports a page for the phone listens on, which the desktop service keeps
  /// reachable from the local network. Outlives the screen that opens them.
  LanOpenPortsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'lanOpenPortsProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$lanOpenPortsHash();

  @$internal
  @override
  LanOpenPorts create() => LanOpenPorts();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Set<int> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Set<int>>(value),
    );
  }
}

String _$lanOpenPortsHash() => r'e703e294367b74e80f791e804f531c0c37e3520d';

/// The ports a page for the phone listens on, which the desktop service keeps
/// reachable from the local network. Outlives the screen that opens them.

abstract class _$LanOpenPorts extends $Notifier<Set<int>> {
  Set<int> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Set<int>, Set<int>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Set<int>, Set<int>>,
              Set<int>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The listener lives exactly as long as the screen showing its code.

@ProviderFor(LanImportController)
final lanImportControllerProvider = LanImportControllerProvider._();

/// The listener lives exactly as long as the screen showing its code.
final class LanImportControllerProvider
    extends $NotifierProvider<LanImportController, LanImportState> {
  /// The listener lives exactly as long as the screen showing its code.
  LanImportControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'lanImportControllerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$lanImportControllerHash();

  @$internal
  @override
  LanImportController create() => LanImportController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(LanImportState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<LanImportState>(value),
    );
  }
}

String _$lanImportControllerHash() =>
    r'eb7088a9fec7414b953691b3b81e74bf81ecf6e6';

/// The listener lives exactly as long as the screen showing its code.

abstract class _$LanImportController extends $Notifier<LanImportState> {
  LanImportState build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<LanImportState, LanImportState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<LanImportState, LanImportState>,
              LanImportState,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
