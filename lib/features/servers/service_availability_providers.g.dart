// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'service_availability_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The server is read, not watched: any write to the server list would
/// otherwise log in and ask again.

@ProviderFor(serviceAvailability)
final serviceAvailabilityProvider = ServiceAvailabilityFamily._();

/// The server is read, not watched: any write to the server list would
/// otherwise log in and ask again.

final class ServiceAvailabilityProvider
    extends
        $FunctionalProvider<
          AsyncValue<ServiceCheck>,
          ServiceCheck,
          FutureOr<ServiceCheck>
        >
    with $FutureModifier<ServiceCheck>, $FutureProvider<ServiceCheck> {
  /// The server is read, not watched: any write to the server list would
  /// otherwise log in and ask again.
  ServiceAvailabilityProvider._({
    required ServiceAvailabilityFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'serviceAvailabilityProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$serviceAvailabilityHash();

  @override
  String toString() {
    return r'serviceAvailabilityProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<ServiceCheck> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<ServiceCheck> create(Ref ref) {
    final argument = this.argument as String;
    return serviceAvailability(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is ServiceAvailabilityProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$serviceAvailabilityHash() =>
    r'e2d46a5040eea6abb605024d24a6f6cf7819945a';

/// The server is read, not watched: any write to the server list would
/// otherwise log in and ask again.

final class ServiceAvailabilityFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<ServiceCheck>, String> {
  ServiceAvailabilityFamily._()
    : super(
        retry: null,
        name: r'serviceAvailabilityProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The server is read, not watched: any write to the server list would
  /// otherwise log in and ask again.

  ServiceAvailabilityProvider call(String serverId) =>
      ServiceAvailabilityProvider._(argument: serverId, from: this);

  @override
  String toString() => r'serviceAvailabilityProvider';
}
