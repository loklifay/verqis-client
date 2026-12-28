// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'glass_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The glass the built-in glass themes wear, a custom theme keeps its own.

@ProviderFor(GlassLookController)
final glassLookControllerProvider = GlassLookControllerProvider._();

/// The glass the built-in glass themes wear, a custom theme keeps its own.
final class GlassLookControllerProvider
    extends $NotifierProvider<GlassLookController, GlassLook> {
  /// The glass the built-in glass themes wear, a custom theme keeps its own.
  GlassLookControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'glassLookControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$glassLookControllerHash();

  @$internal
  @override
  GlassLookController create() => GlassLookController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(GlassLook value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<GlassLook>(value),
    );
  }
}

String _$glassLookControllerHash() =>
    r'3a845a0fc14bb34c1360b780aa26d369d60ce1b6';

/// The glass the built-in glass themes wear, a custom theme keeps its own.

abstract class _$GlassLookController extends $Notifier<GlassLook> {
  GlassLook build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<GlassLook, GlassLook>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<GlassLook, GlassLook>,
              GlassLook,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Null while the theme a brightness wears has solid surfaces.

@ProviderFor(themeGlass)
final themeGlassProvider = ThemeGlassFamily._();

/// Null while the theme a brightness wears has solid surfaces.

final class ThemeGlassProvider
    extends $FunctionalProvider<GlassLook?, GlassLook?, GlassLook?>
    with $Provider<GlassLook?> {
  /// Null while the theme a brightness wears has solid surfaces.
  ThemeGlassProvider._({
    required ThemeGlassFamily super.from,
    required Brightness super.argument,
  }) : super(
         retry: null,
         name: r'themeGlassProvider',
         isAutoDispose: false,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$themeGlassHash();

  @override
  String toString() {
    return r'themeGlassProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<GlassLook?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  GlassLook? create(Ref ref) {
    final argument = this.argument as Brightness;
    return themeGlass(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(GlassLook? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<GlassLook?>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ThemeGlassProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$themeGlassHash() => r'cdc0775c243af77be8b8bdb7d10121b07f80d41c';

/// Null while the theme a brightness wears has solid surfaces.

final class ThemeGlassFamily extends $Family
    with $FunctionalFamilyOverride<GlassLook?, Brightness> {
  ThemeGlassFamily._()
    : super(
        retry: null,
        name: r'themeGlassProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: false,
      );

  /// Null while the theme a brightness wears has solid surfaces.

  ThemeGlassProvider call(Brightness slot) =>
      ThemeGlassProvider._(argument: slot, from: this);

  @override
  String toString() => r'themeGlassProvider';
}
