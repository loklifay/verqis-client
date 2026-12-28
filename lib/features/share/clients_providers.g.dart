// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'clients_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// A cache the list of accesses fills, borrowed to refuse a taken name. Empty
/// until that list has been opened once.

@ProviderFor(KnownDeviceNames)
final knownDeviceNamesProvider = KnownDeviceNamesProvider._();

/// A cache the list of accesses fills, borrowed to refuse a taken name. Empty
/// until that list has been opened once.
final class KnownDeviceNamesProvider
    extends $NotifierProvider<KnownDeviceNames, Map<String, DeviceNames>> {
  /// A cache the list of accesses fills, borrowed to refuse a taken name. Empty
  /// until that list has been opened once.
  KnownDeviceNamesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'knownDeviceNamesProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$knownDeviceNamesHash();

  @$internal
  @override
  KnownDeviceNames create() => KnownDeviceNames();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Map<String, DeviceNames> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Map<String, DeviceNames>>(value),
    );
  }
}

String _$knownDeviceNamesHash() => r'69d0fda3a7458798458e335b5cdcb251e4f97143';

/// A cache the list of accesses fills, borrowed to refuse a taken name. Empty
/// until that list has been opened once.

abstract class _$KnownDeviceNames extends $Notifier<Map<String, DeviceNames>> {
  Map<String, DeviceNames> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref as $Ref<Map<String, DeviceNames>, Map<String, DeviceNames>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Map<String, DeviceNames>, Map<String, DeviceNames>>,
              Map<String, DeviceNames>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// What each list read last, shown only to read while it is read again.

@ProviderFor(LastClientsViews)
final lastClientsViewsProvider = LastClientsViewsProvider._();

/// What each list read last, shown only to read while it is read again.
final class LastClientsViewsProvider
    extends
        $NotifierProvider<
          LastClientsViews,
          Map<(String, String), ClientsView>
        > {
  /// What each list read last, shown only to read while it is read again.
  LastClientsViewsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'lastClientsViewsProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$lastClientsViewsHash();

  @$internal
  @override
  LastClientsViews create() => LastClientsViews();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Map<(String, String), ClientsView> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Map<(String, String), ClientsView>>(
        value,
      ),
    );
  }
}

String _$lastClientsViewsHash() => r'ea81ab4e20496a8d915bca4ac9209f98b60cda47';

/// What each list read last, shown only to read while it is read again.

abstract class _$LastClientsViews
    extends $Notifier<Map<(String, String), ClientsView>> {
  Map<(String, String), ClientsView> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref
            as $Ref<
              Map<(String, String), ClientsView>,
              Map<(String, String), ClientsView>
            >;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<
                Map<(String, String), ClientsView>,
                Map<(String, String), ClientsView>
              >,
              Map<(String, String), ClientsView>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Read afresh on every opening: the original client edits the same file.
/// Writes go one at a time, as each rewrites the same files.

@ProviderFor(ClientsController)
final clientsControllerProvider = ClientsControllerFamily._();

/// Read afresh on every opening: the original client edits the same file.
/// Writes go one at a time, as each rewrites the same files.
final class ClientsControllerProvider
    extends $AsyncNotifierProvider<ClientsController, ClientsView> {
  /// Read afresh on every opening: the original client edits the same file.
  /// Writes go one at a time, as each rewrites the same files.
  ClientsControllerProvider._({
    required ClientsControllerFamily super.from,
    required (String, String) super.argument,
  }) : super(
         retry: null,
         name: r'clientsControllerProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$clientsControllerHash();

  @override
  String toString() {
    return r'clientsControllerProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  ClientsController create() => ClientsController();

  @override
  bool operator ==(Object other) {
    return other is ClientsControllerProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$clientsControllerHash() => r'9452a202f1e6e3c83f7ec7174e941604c220f44a';

/// Read afresh on every opening: the original client edits the same file.
/// Writes go one at a time, as each rewrites the same files.

final class ClientsControllerFamily extends $Family
    with
        $ClassFamilyOverride<
          ClientsController,
          AsyncValue<ClientsView>,
          ClientsView,
          FutureOr<ClientsView>,
          (String, String)
        > {
  ClientsControllerFamily._()
    : super(
        retry: null,
        name: r'clientsControllerProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Read afresh on every opening: the original client edits the same file.
  /// Writes go one at a time, as each rewrites the same files.

  ClientsControllerProvider call(String serverId, String containerName) =>
      ClientsControllerProvider._(
        argument: (serverId, containerName),
        from: this,
      );

  @override
  String toString() => r'clientsControllerProvider';
}

/// Read afresh on every opening: the original client edits the same file.
/// Writes go one at a time, as each rewrites the same files.

abstract class _$ClientsController extends $AsyncNotifier<ClientsView> {
  late final _$args = ref.$arg as (String, String);
  String get serverId => _$args.$1;
  String get containerName => _$args.$2;

  FutureOr<ClientsView> build(String serverId, String containerName);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<ClientsView>, ClientsView>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<ClientsView>, ClientsView>,
              AsyncValue<ClientsView>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args.$1, _$args.$2));
  }
}
