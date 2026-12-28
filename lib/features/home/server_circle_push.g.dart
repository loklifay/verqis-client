// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'server_circle_push.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The circle of servers a live session should hold, as the config carries
/// it. Null without a session, so nothing is built for one nobody raised.

@ProviderFor(liveServerCircle)
final liveServerCircleProvider = LiveServerCircleProvider._();

/// The circle of servers a live session should hold, as the config carries
/// it. Null without a session, so nothing is built for one nobody raised.

final class LiveServerCircleProvider
    extends $FunctionalProvider<String?, String?, String?>
    with $Provider<String?> {
  /// The circle of servers a live session should hold, as the config carries
  /// it. Null without a session, so nothing is built for one nobody raised.
  LiveServerCircleProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'liveServerCircleProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$liveServerCircleHash();

  @$internal
  @override
  $ProviderElement<String?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  String? create(Ref ref) {
    return liveServerCircle(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(String? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<String?>(value),
    );
  }
}

String _$liveServerCircleHash() => r'7a42001e3b6c35f0e5edf840598473a08ce9d4ff';

/// Hands the session the circle wherever it differs from what the session
/// holds: a server added, removed or moved, or the part switched.

@ProviderFor(serverCirclePush)
final serverCirclePushProvider = ServerCirclePushProvider._();

/// Hands the session the circle wherever it differs from what the session
/// holds: a server added, removed or moved, or the part switched.

final class ServerCirclePushProvider
    extends $FunctionalProvider<void, void, void>
    with $Provider<void> {
  /// Hands the session the circle wherever it differs from what the session
  /// holds: a server added, removed or moved, or the part switched.
  ServerCirclePushProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'serverCirclePushProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$serverCirclePushHash();

  @$internal
  @override
  $ProviderElement<void> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  void create(Ref ref) {
    return serverCirclePush(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$serverCirclePushHash() => r'00718eafba2f8e1b848b4dd5960192cd3ded8e14';
