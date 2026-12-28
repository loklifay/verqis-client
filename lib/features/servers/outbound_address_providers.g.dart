// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'outbound_address_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Read over SSH, since the hoster adds and removes them.

@ProviderFor(serverAddresses)
final serverAddressesProvider = ServerAddressesFamily._();

/// Read over SSH, since the hoster adds and removes them.

final class ServerAddressesProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<String>>,
          List<String>,
          FutureOr<List<String>>
        >
    with $FutureModifier<List<String>>, $FutureProvider<List<String>> {
  /// Read over SSH, since the hoster adds and removes them.
  ServerAddressesProvider._({
    required ServerAddressesFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'serverAddressesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$serverAddressesHash();

  @override
  String toString() {
    return r'serverAddressesProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<List<String>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<String>> create(Ref ref) {
    final argument = this.argument as String;
    return serverAddresses(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is ServerAddressesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$serverAddressesHash() => r'cc038adce868fee99a73cca2365b458f34ca1236';

/// Read over SSH, since the hoster adds and removes them.

final class ServerAddressesFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<List<String>>, String> {
  ServerAddressesFamily._()
    : super(
        retry: null,
        name: r'serverAddressesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Read over SSH, since the hoster adds and removes them.

  ServerAddressesProvider call(String serverId) =>
      ServerAddressesProvider._(argument: serverId, from: this);

  @override
  String toString() => r'serverAddressesProvider';
}
