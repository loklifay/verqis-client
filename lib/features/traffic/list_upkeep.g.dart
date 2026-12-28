// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'list_upkeep.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// A desktop runs for days, and a daily list would otherwise arrive once. The
/// rule sources and the shared Telegram list each keep their own interval and
/// are asked apart, so one that fails leaves the other to arrive.

@ProviderFor(ListUpkeep)
final listUpkeepProvider = ListUpkeepProvider._();

/// A desktop runs for days, and a daily list would otherwise arrive once. The
/// rule sources and the shared Telegram list each keep their own interval and
/// are asked apart, so one that fails leaves the other to arrive.
final class ListUpkeepProvider extends $NotifierProvider<ListUpkeep, void> {
  /// A desktop runs for days, and a daily list would otherwise arrive once. The
  /// rule sources and the shared Telegram list each keep their own interval and
  /// are asked apart, so one that fails leaves the other to arrive.
  ListUpkeepProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'listUpkeepProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$listUpkeepHash();

  @$internal
  @override
  ListUpkeep create() => ListUpkeep();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$listUpkeepHash() => r'41ec40bf0712b229945dbec7355f410d0f62cf0d';

/// A desktop runs for days, and a daily list would otherwise arrive once. The
/// rule sources and the shared Telegram list each keep their own interval and
/// are asked apart, so one that fails leaves the other to arrive.

abstract class _$ListUpkeep extends $Notifier<void> {
  void build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<void, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<void, void>,
              void,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
