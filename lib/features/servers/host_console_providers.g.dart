// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'host_console_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Apart from [HostConsoleController], so a chunk rebuilds only the
/// lines that show it. The controller watches it to keep it alive.

@ProviderFor(hostConsoleLive)
final hostConsoleLiveProvider = HostConsoleLiveFamily._();

/// Apart from [HostConsoleController], so a chunk rebuilds only the
/// lines that show it. The controller watches it to keep it alive.

final class HostConsoleLiveProvider
    extends $FunctionalProvider<InstallOutput, InstallOutput, InstallOutput>
    with $Provider<InstallOutput> {
  /// Apart from [HostConsoleController], so a chunk rebuilds only the
  /// lines that show it. The controller watches it to keep it alive.
  HostConsoleLiveProvider._({
    required HostConsoleLiveFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'hostConsoleLiveProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$hostConsoleLiveHash();

  @override
  String toString() {
    return r'hostConsoleLiveProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<InstallOutput> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  InstallOutput create(Ref ref) {
    final argument = this.argument as String;
    return hostConsoleLive(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(InstallOutput value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<InstallOutput>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is HostConsoleLiveProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$hostConsoleLiveHash() => r'd70489d10ffa388c30efef63c5b55d8ef8437e18';

/// Apart from [HostConsoleController], so a chunk rebuilds only the
/// lines that show it. The controller watches it to keep it alive.

final class HostConsoleLiveFamily extends $Family
    with $FunctionalFamilyOverride<InstallOutput, String> {
  HostConsoleLiveFamily._()
    : super(
        retry: null,
        name: r'hostConsoleLiveProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Apart from [HostConsoleController], so a chunk rebuilds only the
  /// lines that show it. The controller watches it to keep it alive.

  HostConsoleLiveProvider call(String serverId) =>
      HostConsoleLiveProvider._(argument: serverId, from: this);

  @override
  String toString() => r'hostConsoleLiveProvider';
}

/// One session for as long as the screen is open, closed with it: a login per
/// line would be slow and fill the auth log.

@ProviderFor(HostConsoleController)
final hostConsoleControllerProvider = HostConsoleControllerFamily._();

/// One session for as long as the screen is open, closed with it: a login per
/// line would be slow and fill the auth log.
final class HostConsoleControllerProvider
    extends $AsyncNotifierProvider<HostConsoleController, HostConsole> {
  /// One session for as long as the screen is open, closed with it: a login per
  /// line would be slow and fill the auth log.
  HostConsoleControllerProvider._({
    required HostConsoleControllerFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'hostConsoleControllerProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$hostConsoleControllerHash();

  @override
  String toString() {
    return r'hostConsoleControllerProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  HostConsoleController create() => HostConsoleController();

  @override
  bool operator ==(Object other) {
    return other is HostConsoleControllerProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$hostConsoleControllerHash() =>
    r'0abf3976927787d7da373aa1e428e0b18ad531ac';

/// One session for as long as the screen is open, closed with it: a login per
/// line would be slow and fill the auth log.

final class HostConsoleControllerFamily extends $Family
    with
        $ClassFamilyOverride<
          HostConsoleController,
          AsyncValue<HostConsole>,
          HostConsole,
          FutureOr<HostConsole>,
          String
        > {
  HostConsoleControllerFamily._()
    : super(
        retry: null,
        name: r'hostConsoleControllerProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// One session for as long as the screen is open, closed with it: a login per
  /// line would be slow and fill the auth log.

  HostConsoleControllerProvider call(String serverId) =>
      HostConsoleControllerProvider._(argument: serverId, from: this);

  @override
  String toString() => r'hostConsoleControllerProvider';
}

/// One session for as long as the screen is open, closed with it: a login per
/// line would be slow and fill the auth log.

abstract class _$HostConsoleController extends $AsyncNotifier<HostConsole> {
  late final _$args = ref.$arg as String;
  String get serverId => _$args;

  FutureOr<HostConsole> build(String serverId);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<HostConsole>, HostConsole>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<HostConsole>, HostConsole>,
              AsyncValue<HostConsole>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args));
  }
}
