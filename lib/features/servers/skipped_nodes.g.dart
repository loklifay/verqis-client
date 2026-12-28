// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'skipped_nodes.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// What the last pasted group left out, until it is shown. Never stored.

@ProviderFor(ImportSkips)
final importSkipsProvider = ImportSkipsProvider._();

/// What the last pasted group left out, until it is shown. Never stored.
final class ImportSkipsProvider
    extends
        $NotifierProvider<
          ImportSkips,
          ({String groupId, List<SkippedNode> nodes})?
        > {
  /// What the last pasted group left out, until it is shown. Never stored.
  ImportSkipsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'importSkipsProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$importSkipsHash();

  @$internal
  @override
  ImportSkips create() => ImportSkips();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(
    ({String groupId, List<SkippedNode> nodes})? value,
  ) {
    return $ProviderOverride(
      origin: this,
      providerOverride:
          $SyncValueProvider<({String groupId, List<SkippedNode> nodes})?>(
            value,
          ),
    );
  }
}

String _$importSkipsHash() => r'a0abe988c43c1e07811c320c2c4a52fe2e6a4fda';

/// What the last pasted group left out, until it is shown. Never stored.

abstract class _$ImportSkips
    extends $Notifier<({String groupId, List<SkippedNode> nodes})?> {
  ({String groupId, List<SkippedNode> nodes})? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref
            as $Ref<
              ({String groupId, List<SkippedNode> nodes})?,
              ({String groupId, List<SkippedNode> nodes})?
            >;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<
                ({String groupId, List<SkippedNode> nodes})?,
                ({String groupId, List<SkippedNode> nodes})?
              >,
              ({String groupId, List<SkippedNode> nodes})?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
