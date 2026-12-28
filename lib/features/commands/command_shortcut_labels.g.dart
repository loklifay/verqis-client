// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'command_shortcut_labels.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Android alone pins commands.

@ProviderFor(commandShortcutLabelsKept)
final commandShortcutLabelsKeptProvider = CommandShortcutLabelsKeptProvider._();

/// Android alone pins commands.

final class CommandShortcutLabelsKeptProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Android alone pins commands.
  CommandShortcutLabelsKeptProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'commandShortcutLabelsKeptProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$commandShortcutLabelsKeptHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return commandShortcutLabelsKept(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$commandShortcutLabelsKeptHash() =>
    r'fca867a9366591a1a33a76b4b29a9866f66156d3';

/// Keeps the pinned server shortcuts under the names the streamer mode leaves,
/// told at every start as well.

@ProviderFor(CommandShortcutLabels)
final commandShortcutLabelsProvider = CommandShortcutLabelsProvider._();

/// Keeps the pinned server shortcuts under the names the streamer mode leaves,
/// told at every start as well.
final class CommandShortcutLabelsProvider
    extends $NotifierProvider<CommandShortcutLabels, void> {
  /// Keeps the pinned server shortcuts under the names the streamer mode leaves,
  /// told at every start as well.
  CommandShortcutLabelsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'commandShortcutLabelsProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$commandShortcutLabelsHash();

  @$internal
  @override
  CommandShortcutLabels create() => CommandShortcutLabels();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$commandShortcutLabelsHash() =>
    r'50ae8ad7908544aa9d1fecee46a2df4229a0027d';

/// Keeps the pinned server shortcuts under the names the streamer mode leaves,
/// told at every start as well.

abstract class _$CommandShortcutLabels extends $Notifier<void> {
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
