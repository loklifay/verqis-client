// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'ping_order.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// By the last finished measurement: rows that moved with every answer of a
/// run would slip from under the finger.

@ProviderFor(PingOrder)
final pingOrderProvider = PingOrderProvider._();

/// By the last finished measurement: rows that moved with every answer of a
/// run would slip from under the finger.
final class PingOrderProvider
    extends $NotifierProvider<PingOrder, ServerOrder> {
  /// By the last finished measurement: rows that moved with every answer of a
  /// run would slip from under the finger.
  PingOrderProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'pingOrderProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$pingOrderHash();

  @$internal
  @override
  PingOrder create() => PingOrder();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ServerOrder value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ServerOrder>(value),
    );
  }
}

String _$pingOrderHash() => r'b325b5963f55fdcb9b52c044e96834fee2c9536e';

/// By the last finished measurement: rows that moved with every answer of a
/// run would slip from under the finger.

abstract class _$PingOrder extends $Notifier<ServerOrder> {
  ServerOrder build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<ServerOrder, ServerOrder>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<ServerOrder, ServerOrder>,
              ServerOrder,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
