// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'network_servers_push.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The servers of networks a live session should hold, as the config carries
/// them. Null without a session, so nothing is built for one nobody raised.

@ProviderFor(liveNetworkServers)
final liveNetworkServersProvider = LiveNetworkServersProvider._();

/// The servers of networks a live session should hold, as the config carries
/// them. Null without a session, so nothing is built for one nobody raised.

final class LiveNetworkServersProvider
    extends $FunctionalProvider<String?, String?, String?>
    with $Provider<String?> {
  /// The servers of networks a live session should hold, as the config carries
  /// them. Null without a session, so nothing is built for one nobody raised.
  LiveNetworkServersProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'liveNetworkServersProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$liveNetworkServersHash();

  @$internal
  @override
  $ProviderElement<String?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  String? create(Ref ref) {
    return liveNetworkServers(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(String? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<String?>(value),
    );
  }
}

String _$liveNetworkServersHash() =>
    r'c89b74dc7681b2a695d269389d5396f1565bd690';

/// Hands the session the rules wherever they differ from what it holds. A list
/// held back for its files is retried when a table arrives too.

@ProviderFor(networkServersPush)
final networkServersPushProvider = NetworkServersPushProvider._();

/// Hands the session the rules wherever they differ from what it holds. A list
/// held back for its files is retried when a table arrives too.

final class NetworkServersPushProvider
    extends $FunctionalProvider<void, void, void>
    with $Provider<void> {
  /// Hands the session the rules wherever they differ from what it holds. A list
  /// held back for its files is retried when a table arrives too.
  NetworkServersPushProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'networkServersPushProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$networkServersPushHash();

  @$internal
  @override
  $ProviderElement<void> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  void create(Ref ref) {
    return networkServersPush(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$networkServersPushHash() =>
    r'1cacffeca3114e7858f4252e8020656f6df6c244';
