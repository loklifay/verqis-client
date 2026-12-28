// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'session_dpi_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Null for a session whose config this window cannot read, and with none up.

@ProviderFor(liveSessionDpi)
final liveSessionDpiProvider = LiveSessionDpiProvider._();

/// Null for a session whose config this window cannot read, and with none up.

final class LiveSessionDpiProvider
    extends $FunctionalProvider<SessionDpi?, SessionDpi?, SessionDpi?>
    with $Provider<SessionDpi?> {
  /// Null for a session whose config this window cannot read, and with none up.
  LiveSessionDpiProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'liveSessionDpiProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$liveSessionDpiHash();

  @$internal
  @override
  $ProviderElement<SessionDpi?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  SessionDpi? create(Ref ref) {
    return liveSessionDpi(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SessionDpi? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SessionDpi?>(value),
    );
  }
}

String _$liveSessionDpiHash() => r'78c4f5d5802bc45febc54f932071f8e2c711846e';

/// The next connection's, null while it cannot be built.

@ProviderFor(nextSessionDpi)
final nextSessionDpiProvider = NextSessionDpiProvider._();

/// The next connection's, null while it cannot be built.

final class NextSessionDpiProvider
    extends $FunctionalProvider<SessionDpi?, SessionDpi?, SessionDpi?>
    with $Provider<SessionDpi?> {
  /// The next connection's, null while it cannot be built.
  NextSessionDpiProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'nextSessionDpiProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$nextSessionDpiHash();

  @$internal
  @override
  $ProviderElement<SessionDpi?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  SessionDpi? create(Ref ref) {
    return nextSessionDpi(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SessionDpi? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SessionDpi?>(value),
    );
  }
}

String _$nextSessionDpiHash() => r'c19f718b498598fea4d05b3894fd638c47fd4921';
