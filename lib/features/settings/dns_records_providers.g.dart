// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'dns_records_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Why the records being edited would not act on the connection chosen now,
/// null where they do or nothing says otherwise.

@ProviderFor(dnsRecordsIdleNow)
final dnsRecordsIdleNowProvider = DnsRecordsIdleNowProvider._();

/// Why the records being edited would not act on the connection chosen now,
/// null where they do or nothing says otherwise.

final class DnsRecordsIdleNowProvider
    extends
        $FunctionalProvider<DnsRecordsIdle?, DnsRecordsIdle?, DnsRecordsIdle?>
    with $Provider<DnsRecordsIdle?> {
  /// Why the records being edited would not act on the connection chosen now,
  /// null where they do or nothing says otherwise.
  DnsRecordsIdleNowProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dnsRecordsIdleNowProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dnsRecordsIdleNowHash();

  @$internal
  @override
  $ProviderElement<DnsRecordsIdle?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  DnsRecordsIdle? create(Ref ref) {
    return dnsRecordsIdleNow(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DnsRecordsIdle? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DnsRecordsIdle?>(value),
    );
  }
}

String _$dnsRecordsIdleNowHash() => r'd1840e330fab4b0b351e4f0991a2d4f45daf41dc';

/// The policy being edited as a session on the active server would route by it,
/// the sets of its key and its subscription included.

@ProviderFor(dnsRecordsRules)
final dnsRecordsRulesProvider = DnsRecordsRulesProvider._();

/// The policy being edited as a session on the active server would route by it,
/// the sets of its key and its subscription included.

final class DnsRecordsRulesProvider
    extends $FunctionalProvider<TrafficPolicy, TrafficPolicy, TrafficPolicy>
    with $Provider<TrafficPolicy> {
  /// The policy being edited as a session on the active server would route by it,
  /// the sets of its key and its subscription included.
  DnsRecordsRulesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dnsRecordsRulesProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dnsRecordsRulesHash();

  @$internal
  @override
  $ProviderElement<TrafficPolicy> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  TrafficPolicy create(Ref ref) {
    return dnsRecordsRules(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(TrafficPolicy value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<TrafficPolicy>(value),
    );
  }
}

String _$dnsRecordsRulesHash() => r'1aca05a6a1f5d8dbccb0b9d0c0c4c9b59077293a';

@ProviderFor(serviceAnswersDnsRecords)
final serviceAnswersDnsRecordsProvider = ServiceAnswersDnsRecordsProvider._();

final class ServiceAnswersDnsRecordsProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  ServiceAnswersDnsRecordsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'serviceAnswersDnsRecordsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$serviceAnswersDnsRecordsHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return serviceAnswersDnsRecords(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$serviceAnswersDnsRecordsHash() =>
    r'7909edb91b2bd3ac6ab0497a301ff999aa1c84fb';

/// The names the application asks for itself: what it fetches, its servers and
/// what its own checks of a connection look up.

@ProviderFor(applicationNames)
final applicationNamesProvider = ApplicationNamesProvider._();

/// The names the application asks for itself: what it fetches, its servers and
/// what its own checks of a connection look up.

final class ApplicationNamesProvider
    extends $FunctionalProvider<Set<String>, Set<String>, Set<String>>
    with $Provider<Set<String>> {
  /// The names the application asks for itself: what it fetches, its servers and
  /// what its own checks of a connection look up.
  ApplicationNamesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'applicationNamesProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$applicationNamesHash();

  @$internal
  @override
  $ProviderElement<Set<String>> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  Set<String> create(Ref ref) {
    return applicationNames(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Set<String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Set<String>>(value),
    );
  }
}

String _$applicationNamesHash() => r'5d65b69946b4990741141f69527ae865b46d1ed1';
