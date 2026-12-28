// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'local_session_conflicts.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The rules a session with no server would be refused for.

@ProviderFor(localSessionConflicts)
final localSessionConflictsProvider = LocalSessionConflictsProvider._();

/// The rules a session with no server would be refused for.

final class LocalSessionConflictsProvider
    extends
        $FunctionalProvider<
          List<TrafficRule>,
          List<TrafficRule>,
          List<TrafficRule>
        >
    with $Provider<List<TrafficRule>> {
  /// The rules a session with no server would be refused for.
  LocalSessionConflictsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'localSessionConflictsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$localSessionConflictsHash();

  @$internal
  @override
  $ProviderElement<List<TrafficRule>> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  List<TrafficRule> create(Ref ref) {
    return localSessionConflicts(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<TrafficRule> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<TrafficRule>>(value),
    );
  }
}

String _$localSessionConflictsHash() =>
    r'3f86564086ae8338f53da936c41b904d3bcb86c4';
