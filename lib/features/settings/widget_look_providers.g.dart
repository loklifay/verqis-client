// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'widget_look_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// How see-through a newly placed widget's card is, in percent. Null where
/// there is no widget. Read anew on every visit, as each widget's configure
/// screen edits its own copy.

@ProviderFor(WidgetTransparencyController)
final widgetTransparencyControllerProvider =
    WidgetTransparencyControllerProvider._();

/// How see-through a newly placed widget's card is, in percent. Null where
/// there is no widget. Read anew on every visit, as each widget's configure
/// screen edits its own copy.
final class WidgetTransparencyControllerProvider
    extends $AsyncNotifierProvider<WidgetTransparencyController, int?> {
  /// How see-through a newly placed widget's card is, in percent. Null where
  /// there is no widget. Read anew on every visit, as each widget's configure
  /// screen edits its own copy.
  WidgetTransparencyControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'widgetTransparencyControllerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$widgetTransparencyControllerHash();

  @$internal
  @override
  WidgetTransparencyController create() => WidgetTransparencyController();
}

String _$widgetTransparencyControllerHash() =>
    r'64b0513a0aabc942bed2d3d0c7f638cc4cb0e071';

/// How see-through a newly placed widget's card is, in percent. Null where
/// there is no widget. Read anew on every visit, as each widget's configure
/// screen edits its own copy.

abstract class _$WidgetTransparencyController extends $AsyncNotifier<int?> {
  FutureOr<int?> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<int?>, int?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<int?>, int?>,
              AsyncValue<int?>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Asked again whenever the app comes back: the widget is placed on the home
/// screen, never in the app.

@ProviderFor(widgetPlaced)
final widgetPlacedProvider = WidgetPlacedProvider._();

/// Asked again whenever the app comes back: the widget is placed on the home
/// screen, never in the app.

final class WidgetPlacedProvider
    extends $FunctionalProvider<AsyncValue<bool>, bool, FutureOr<bool>>
    with $FutureModifier<bool>, $FutureProvider<bool> {
  /// Asked again whenever the app comes back: the widget is placed on the home
  /// screen, never in the app.
  WidgetPlacedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'widgetPlacedProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$widgetPlacedHash();

  @$internal
  @override
  $FutureProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<bool> create(Ref ref) {
    return widgetPlaced(ref);
  }
}

String _$widgetPlacedHash() => r'7021b2148c26514cd864d425dd4891917b4ae9f0';
