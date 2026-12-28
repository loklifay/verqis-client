// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'connect_readiness.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(connectBlock)
final connectBlockProvider = ConnectBlockProvider._();

final class ConnectBlockProvider
    extends $FunctionalProvider<ConnectBlock?, ConnectBlock?, ConnectBlock?>
    with $Provider<ConnectBlock?> {
  ConnectBlockProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'connectBlockProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$connectBlockHash();

  @$internal
  @override
  $ProviderElement<ConnectBlock?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ConnectBlock? create(Ref ref) {
    return connectBlock(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ConnectBlock? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ConnectBlock?>(value),
    );
  }
}

String _$connectBlockHash() => r'77ea2becf00fb09af994f91414ebbb0f2b4633dd';
