// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'obfuscation_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Never cached across screens: the file can be edited by somebody else.

@ProviderFor(ObfuscationController)
final obfuscationControllerProvider = ObfuscationControllerFamily._();

/// Never cached across screens: the file can be edited by somebody else.
final class ObfuscationControllerProvider
    extends $AsyncNotifierProvider<ObfuscationController, ObfuscationView> {
  /// Never cached across screens: the file can be edited by somebody else.
  ObfuscationControllerProvider._({
    required ObfuscationControllerFamily super.from,
    required (String, String) super.argument,
  }) : super(
         retry: null,
         name: r'obfuscationControllerProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$obfuscationControllerHash();

  @override
  String toString() {
    return r'obfuscationControllerProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  ObfuscationController create() => ObfuscationController();

  @override
  bool operator ==(Object other) {
    return other is ObfuscationControllerProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$obfuscationControllerHash() =>
    r'092b5a90177e205238194db49df718b30dc0270e';

/// Never cached across screens: the file can be edited by somebody else.

final class ObfuscationControllerFamily extends $Family
    with
        $ClassFamilyOverride<
          ObfuscationController,
          AsyncValue<ObfuscationView>,
          ObfuscationView,
          FutureOr<ObfuscationView>,
          (String, String)
        > {
  ObfuscationControllerFamily._()
    : super(
        retry: null,
        name: r'obfuscationControllerProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Never cached across screens: the file can be edited by somebody else.

  ObfuscationControllerProvider call(String serverId, String containerName) =>
      ObfuscationControllerProvider._(
        argument: (serverId, containerName),
        from: this,
      );

  @override
  String toString() => r'obfuscationControllerProvider';
}

/// Never cached across screens: the file can be edited by somebody else.

abstract class _$ObfuscationController extends $AsyncNotifier<ObfuscationView> {
  late final _$args = ref.$arg as (String, String);
  String get serverId => _$args.$1;
  String get containerName => _$args.$2;

  FutureOr<ObfuscationView> build(String serverId, String containerName);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<ObfuscationView>, ObfuscationView>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<ObfuscationView>, ObfuscationView>,
              AsyncValue<ObfuscationView>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args.$1, _$args.$2));
  }
}
