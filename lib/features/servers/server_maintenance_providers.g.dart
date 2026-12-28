// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'server_maintenance_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Runs whenever a session is open anyway, so a container installed elsewhere
/// does not stay invisible.

@ProviderFor(ServerScanController)
final serverScanControllerProvider = ServerScanControllerProvider._();

/// Runs whenever a session is open anyway, so a container installed elsewhere
/// does not stay invisible.
final class ServerScanControllerProvider
    extends $AsyncNotifierProvider<ServerScanController, void> {
  /// Runs whenever a session is open anyway, so a container installed elsewhere
  /// does not stay invisible.
  ServerScanControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'serverScanControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$serverScanControllerHash();

  @$internal
  @override
  ServerScanController create() => ServerScanController();
}

String _$serverScanControllerHash() =>
    r'ab33a77c5c6aa9dcee14c9e9a4d513ef9ffe7eab';

/// Runs whenever a session is open anyway, so a container installed elsewhere
/// does not stay invisible.

abstract class _$ServerScanController extends $AsyncNotifier<void> {
  FutureOr<void> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<void>, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<void>, void>,
              AsyncValue<void>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// What each server's machine runs, as this run's scans found it: an action
/// the machine cannot take is hidden once known, and refused before then.

@ProviderFor(ServerHostController)
final serverHostControllerProvider = ServerHostControllerProvider._();

/// What each server's machine runs, as this run's scans found it: an action
/// the machine cannot take is hidden once known, and refused before then.
final class ServerHostControllerProvider
    extends $NotifierProvider<ServerHostController, Map<String, ServerHost>> {
  /// What each server's machine runs, as this run's scans found it: an action
  /// the machine cannot take is hidden once known, and refused before then.
  ServerHostControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'serverHostControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$serverHostControllerHash();

  @$internal
  @override
  ServerHostController create() => ServerHostController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Map<String, ServerHost> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Map<String, ServerHost>>(value),
    );
  }
}

String _$serverHostControllerHash() =>
    r'8d744d1555af542cf9a75e3ba5398aa94e49a31e';

/// What each server's machine runs, as this run's scans found it: an action
/// the machine cannot take is hidden once known, and refused before then.

abstract class _$ServerHostController
    extends $Notifier<Map<String, ServerHost>> {
  Map<String, ServerHost> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref as $Ref<Map<String, ServerHost>, Map<String, ServerHost>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Map<String, ServerHost>, Map<String, ServerHost>>,
              Map<String, ServerHost>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Servers whose XRay drops queries to AmneziaDNS, as this run's scans found
/// them: a fact about the machine at that moment, so never stored.

@ProviderFor(XrayDnsBlockController)
final xrayDnsBlockControllerProvider = XrayDnsBlockControllerProvider._();

/// Servers whose XRay drops queries to AmneziaDNS, as this run's scans found
/// them: a fact about the machine at that moment, so never stored.
final class XrayDnsBlockControllerProvider
    extends $NotifierProvider<XrayDnsBlockController, Set<String>> {
  /// Servers whose XRay drops queries to AmneziaDNS, as this run's scans found
  /// them: a fact about the machine at that moment, so never stored.
  XrayDnsBlockControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'xrayDnsBlockControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$xrayDnsBlockControllerHash();

  @$internal
  @override
  XrayDnsBlockController create() => XrayDnsBlockController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Set<String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Set<String>>(value),
    );
  }
}

String _$xrayDnsBlockControllerHash() =>
    r'e044ae95e23ac1872133084a531ea2168fb09994';

/// Servers whose XRay drops queries to AmneziaDNS, as this run's scans found
/// them: a fact about the machine at that moment, so never stored.

abstract class _$XrayDnsBlockController extends $Notifier<Set<String>> {
  Set<String> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Set<String>, Set<String>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Set<String>, Set<String>>,
              Set<String>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The REALITY sites this run's scans found dead, by server: like
/// [XrayDnsBlockController], never stored.

@ProviderFor(XrayDeadSiteController)
final xrayDeadSiteControllerProvider = XrayDeadSiteControllerProvider._();

/// The REALITY sites this run's scans found dead, by server: like
/// [XrayDnsBlockController], never stored.
final class XrayDeadSiteControllerProvider
    extends $NotifierProvider<XrayDeadSiteController, Map<String, String>> {
  /// The REALITY sites this run's scans found dead, by server: like
  /// [XrayDnsBlockController], never stored.
  XrayDeadSiteControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'xrayDeadSiteControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$xrayDeadSiteControllerHash();

  @$internal
  @override
  XrayDeadSiteController create() => XrayDeadSiteController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Map<String, String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Map<String, String>>(value),
    );
  }
}

String _$xrayDeadSiteControllerHash() =>
    r'c78e32c8f21a9a9a4f36888a62aae3570e1c4e14';

/// The REALITY sites this run's scans found dead, by server: like
/// [XrayDnsBlockController], never stored.

abstract class _$XrayDeadSiteController extends $Notifier<Map<String, String>> {
  Map<String, String> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Map<String, String>, Map<String, String>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Map<String, String>, Map<String, String>>,
              Map<String, String>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// What stands behind REALITY on servers with a site of their own, as this
/// run found or left it: like [XrayDnsBlockController], never stored.

@ProviderFor(XrayOwnSiteController)
final xrayOwnSiteControllerProvider = XrayOwnSiteControllerProvider._();

/// What stands behind REALITY on servers with a site of their own, as this
/// run found or left it: like [XrayDnsBlockController], never stored.
final class XrayOwnSiteControllerProvider
    extends
        $NotifierProvider<
          XrayOwnSiteController,
          Map<String, XrayOwnSiteState>
        > {
  /// What stands behind REALITY on servers with a site of their own, as this
  /// run found or left it: like [XrayDnsBlockController], never stored.
  XrayOwnSiteControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'xrayOwnSiteControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$xrayOwnSiteControllerHash();

  @$internal
  @override
  XrayOwnSiteController create() => XrayOwnSiteController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Map<String, XrayOwnSiteState> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Map<String, XrayOwnSiteState>>(
        value,
      ),
    );
  }
}

String _$xrayOwnSiteControllerHash() =>
    r'f26768be533e46387dd9794891c365165b8769ce';

/// What stands behind REALITY on servers with a site of their own, as this
/// run found or left it: like [XrayDnsBlockController], never stored.

abstract class _$XrayOwnSiteController
    extends $Notifier<Map<String, XrayOwnSiteState>> {
  Map<String, XrayOwnSiteState> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref
            as $Ref<
              Map<String, XrayOwnSiteState>,
              Map<String, XrayOwnSiteState>
            >;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<
                Map<String, XrayOwnSiteState>,
                Map<String, XrayOwnSiteState>
              >,
              Map<String, XrayOwnSiteState>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// All are refused while a tunnel is up.

@ProviderFor(ServerMaintenanceController)
final serverMaintenanceControllerProvider =
    ServerMaintenanceControllerProvider._();

/// All are refused while a tunnel is up.
final class ServerMaintenanceControllerProvider
    extends $AsyncNotifierProvider<ServerMaintenanceController, void> {
  /// All are refused while a tunnel is up.
  ServerMaintenanceControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'serverMaintenanceControllerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$serverMaintenanceControllerHash();

  @$internal
  @override
  ServerMaintenanceController create() => ServerMaintenanceController();
}

String _$serverMaintenanceControllerHash() =>
    r'f7be69aaa57f5a0f5dd909f3a67ba3dd845f6970';

/// All are refused while a tunnel is up.

abstract class _$ServerMaintenanceController extends $AsyncNotifier<void> {
  FutureOr<void> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<void>, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<void>, void>,
              AsyncValue<void>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// What keeps [container] on its server, as this device's records stand.

@ProviderFor(protocolDependents)
final protocolDependentsProvider = ProtocolDependentsFamily._();

/// What keeps [container] on its server, as this device's records stand.

final class ProtocolDependentsProvider
    extends
        $FunctionalProvider<
          List<ProtocolDependent>,
          List<ProtocolDependent>,
          List<ProtocolDependent>
        >
    with $Provider<List<ProtocolDependent>> {
  /// What keeps [container] on its server, as this device's records stand.
  ProtocolDependentsProvider._({
    required ProtocolDependentsFamily super.from,
    required (String, String) super.argument,
  }) : super(
         retry: null,
         name: r'protocolDependentsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$protocolDependentsHash();

  @override
  String toString() {
    return r'protocolDependentsProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $ProviderElement<List<ProtocolDependent>> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  List<ProtocolDependent> create(Ref ref) {
    final argument = this.argument as (String, String);
    return protocolDependents(ref, argument.$1, argument.$2);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<ProtocolDependent> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<ProtocolDependent>>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ProtocolDependentsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$protocolDependentsHash() =>
    r'0ce2710663cf52065274bde91daea87b6aefcbf7';

/// What keeps [container] on its server, as this device's records stand.

final class ProtocolDependentsFamily extends $Family
    with $FunctionalFamilyOverride<List<ProtocolDependent>, (String, String)> {
  ProtocolDependentsFamily._()
    : super(
        retry: null,
        name: r'protocolDependentsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// What keeps [container] on its server, as this device's records stand.

  ProtocolDependentsProvider call(String serverId, String containerName) =>
      ProtocolDependentsProvider._(
        argument: (serverId, containerName),
        from: this,
      );

  @override
  String toString() => r'protocolDependentsProvider';
}

/// Any protocol, the last one too. Also forgets the issued client halves,
/// pending accesses and tuning journal of that container.

@ProviderFor(ProtocolRemovalController)
final protocolRemovalControllerProvider = ProtocolRemovalControllerProvider._();

/// Any protocol, the last one too. Also forgets the issued client halves,
/// pending accesses and tuning journal of that container.
final class ProtocolRemovalControllerProvider
    extends $AsyncNotifierProvider<ProtocolRemovalController, void> {
  /// Any protocol, the last one too. Also forgets the issued client halves,
  /// pending accesses and tuning journal of that container.
  ProtocolRemovalControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'protocolRemovalControllerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$protocolRemovalControllerHash();

  @$internal
  @override
  ProtocolRemovalController create() => ProtocolRemovalController();
}

String _$protocolRemovalControllerHash() =>
    r'91bbc6b3f18aaf5a7dc146812a9aafd39b003bc6';

/// Any protocol, the last one too. Also forgets the issued client halves,
/// pending accesses and tuning journal of that container.

abstract class _$ProtocolRemovalController extends $AsyncNotifier<void> {
  FutureOr<void> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<void>, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<void>, void>,
              AsyncValue<void>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(ServiceRemovalController)
final serviceRemovalControllerProvider = ServiceRemovalControllerProvider._();

final class ServiceRemovalControllerProvider
    extends $AsyncNotifierProvider<ServiceRemovalController, void> {
  ServiceRemovalControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'serviceRemovalControllerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$serviceRemovalControllerHash();

  @$internal
  @override
  ServiceRemovalController create() => ServiceRemovalController();
}

String _$serviceRemovalControllerHash() =>
    r'87733e6f845adf50dcc7d768433c78d4184e6fde';

abstract class _$ServiceRemovalController extends $AsyncNotifier<void> {
  FutureOr<void> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<void>, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<void>, void>,
              AsyncValue<void>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
