// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'connect_button_look_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(ConnectButtonSkinController)
final connectButtonSkinControllerProvider =
    ConnectButtonSkinControllerProvider._();

final class ConnectButtonSkinControllerProvider
    extends $NotifierProvider<ConnectButtonSkinController, ConnectButtonSkin> {
  ConnectButtonSkinControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'connectButtonSkinControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$connectButtonSkinControllerHash();

  @$internal
  @override
  ConnectButtonSkinController create() => ConnectButtonSkinController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ConnectButtonSkin value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ConnectButtonSkin>(value),
    );
  }
}

String _$connectButtonSkinControllerHash() =>
    r'3e36db63d45115ba76045c88a927e0a23530b390';

abstract class _$ConnectButtonSkinController
    extends $Notifier<ConnectButtonSkin> {
  ConnectButtonSkin build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<ConnectButtonSkin, ConnectButtonSkin>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<ConnectButtonSkin, ConnectButtonSkin>,
              ConnectButtonSkin,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The picture inside the button, stored among the icon pictures.

@ProviderFor(ConnectButtonPictureController)
final connectButtonPictureControllerProvider =
    ConnectButtonPictureControllerProvider._();

/// The picture inside the button, stored among the icon pictures.
final class ConnectButtonPictureControllerProvider
    extends $NotifierProvider<ConnectButtonPictureController, PictureIcon?> {
  /// The picture inside the button, stored among the icon pictures.
  ConnectButtonPictureControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'connectButtonPictureControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$connectButtonPictureControllerHash();

  @$internal
  @override
  ConnectButtonPictureController create() => ConnectButtonPictureController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(PictureIcon? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<PictureIcon?>(value),
    );
  }
}

String _$connectButtonPictureControllerHash() =>
    r'1e4a28e369e41eab35a61edfd50bf0f642a4b808';

/// The picture inside the button, stored among the icon pictures.

abstract class _$ConnectButtonPictureController
    extends $Notifier<PictureIcon?> {
  PictureIcon? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<PictureIcon?, PictureIcon?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<PictureIcon?, PictureIcon?>,
              PictureIcon?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
