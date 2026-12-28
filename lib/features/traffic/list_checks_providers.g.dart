// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'list_checks_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The updates of fetched lists held back by the control routes and the sets
/// already refused, by the id of the category.

@ProviderFor(ListChecksController)
final listChecksControllerProvider = ListChecksControllerProvider._();

/// The updates of fetched lists held back by the control routes and the sets
/// already refused, by the id of the category.
final class ListChecksControllerProvider
    extends
        $AsyncNotifierProvider<ListChecksController, Map<String, ListCheck>> {
  /// The updates of fetched lists held back by the control routes and the sets
  /// already refused, by the id of the category.
  ListChecksControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'listChecksControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$listChecksControllerHash();

  @$internal
  @override
  ListChecksController create() => ListChecksController();
}

String _$listChecksControllerHash() =>
    r'364d4a7fc9ee5115132a400dcbaaf55ce7c81fcb';

/// The updates of fetched lists held back by the control routes and the sets
/// already refused, by the id of the category.

abstract class _$ListChecksController
    extends $AsyncNotifier<Map<String, ListCheck>> {
  FutureOr<Map<String, ListCheck>> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref
            as $Ref<AsyncValue<Map<String, ListCheck>>, Map<String, ListCheck>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<
                AsyncValue<Map<String, ListCheck>>,
                Map<String, ListCheck>
              >,
              AsyncValue<Map<String, ListCheck>>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
