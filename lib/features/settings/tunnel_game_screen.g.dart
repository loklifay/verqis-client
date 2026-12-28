// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'tunnel_game_screen.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(TunnelGameLevel)
final tunnelGameLevelProvider = TunnelGameLevelProvider._();

final class TunnelGameLevelProvider
    extends $NotifierProvider<TunnelGameLevel, int> {
  TunnelGameLevelProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'tunnelGameLevelProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$tunnelGameLevelHash();

  @$internal
  @override
  TunnelGameLevel create() => TunnelGameLevel();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(int value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<int>(value),
    );
  }
}

String _$tunnelGameLevelHash() => r'99c3c832dd7c30153f396cef3ceb583a79a4ef0c';

abstract class _$TunnelGameLevel extends $Notifier<int> {
  int build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<int, int>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<int, int>,
              int,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
