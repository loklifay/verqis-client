// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'dpi_auto_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Kept here because the router lives for one session. The session reports its
/// whole list, so a sample nobody heard loses nothing.

@ProviderFor(DpiAutoNamesController)
final dpiAutoNamesControllerProvider = DpiAutoNamesControllerProvider._();

/// Kept here because the router lives for one session. The session reports its
/// whole list, so a sample nobody heard loses nothing.
final class DpiAutoNamesControllerProvider
    extends $NotifierProvider<DpiAutoNamesController, List<DpiAutoName>> {
  /// Kept here because the router lives for one session. The session reports its
  /// whole list, so a sample nobody heard loses nothing.
  DpiAutoNamesControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dpiAutoNamesControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dpiAutoNamesControllerHash();

  @$internal
  @override
  DpiAutoNamesController create() => DpiAutoNamesController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<DpiAutoName> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<DpiAutoName>>(value),
    );
  }
}

String _$dpiAutoNamesControllerHash() =>
    r'506a13c92e3dfe16b68419836b701952a62744e0';

/// Kept here because the router lives for one session. The session reports its
/// whole list, so a sample nobody heard loses nothing.

abstract class _$DpiAutoNamesController extends $Notifier<List<DpiAutoName>> {
  List<DpiAutoName> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<List<DpiAutoName>, List<DpiAutoName>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<List<DpiAutoName>, List<DpiAutoName>>,
              List<DpiAutoName>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The rungs of the learned names per network. Recorded where the list is,
/// so a rung the session reports is filed under the network it was read on.

@ProviderFor(DpiNetworkRungsController)
final dpiNetworkRungsControllerProvider = DpiNetworkRungsControllerProvider._();

/// The rungs of the learned names per network. Recorded where the list is,
/// so a rung the session reports is filed under the network it was read on.
final class DpiNetworkRungsControllerProvider
    extends $NotifierProvider<DpiNetworkRungsController, DpiNetworkRungs> {
  /// The rungs of the learned names per network. Recorded where the list is,
  /// so a rung the session reports is filed under the network it was read on.
  DpiNetworkRungsControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dpiNetworkRungsControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dpiNetworkRungsControllerHash();

  @$internal
  @override
  DpiNetworkRungsController create() => DpiNetworkRungsController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DpiNetworkRungs value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DpiNetworkRungs>(value),
    );
  }
}

String _$dpiNetworkRungsControllerHash() =>
    r'eb006b26fd68aeca7a954190ef121aaefbf14b6b';

/// The rungs of the learned names per network. Recorded where the list is,
/// so a rung the session reports is filed under the network it was read on.

abstract class _$DpiNetworkRungsController extends $Notifier<DpiNetworkRungs> {
  DpiNetworkRungs build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<DpiNetworkRungs, DpiNetworkRungs>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<DpiNetworkRungs, DpiNetworkRungs>,
              DpiNetworkRungs,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Names written by hand. Unlike the learned ones they act in a session with
/// no server whether or not it learns, and nothing but a person removes them.

@ProviderFor(DpiManualNamesController)
final dpiManualNamesControllerProvider = DpiManualNamesControllerProvider._();

/// Names written by hand. Unlike the learned ones they act in a session with
/// no server whether or not it learns, and nothing but a person removes them.
final class DpiManualNamesControllerProvider
    extends $NotifierProvider<DpiManualNamesController, List<String>> {
  /// Names written by hand. Unlike the learned ones they act in a session with
  /// no server whether or not it learns, and nothing but a person removes them.
  DpiManualNamesControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dpiManualNamesControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dpiManualNamesControllerHash();

  @$internal
  @override
  DpiManualNamesController create() => DpiManualNamesController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<String>>(value),
    );
  }
}

String _$dpiManualNamesControllerHash() =>
    r'5faa23731e5f251bf0824c42dfe1a675f467c545';

/// Names written by hand. Unlike the learned ones they act in a session with
/// no server whether or not it learns, and nothing but a person removes them.

abstract class _$DpiManualNamesController extends $Notifier<List<String>> {
  List<String> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<List<String>, List<String>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<List<String>, List<String>>,
              List<String>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
