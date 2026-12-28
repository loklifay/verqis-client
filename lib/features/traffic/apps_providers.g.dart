// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'apps_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Kept for the life of the app: asking costs a walk over hundreds of
/// shortcuts or a round trip to the package manager. Asked again after any
/// package changes.

@ProviderFor(installedApps)
final installedAppsProvider = InstalledAppsProvider._();

/// Kept for the life of the app: asking costs a walk over hundreds of
/// shortcuts or a round trip to the package manager. Asked again after any
/// package changes.

final class InstalledAppsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<InstalledApp>>,
          List<InstalledApp>,
          FutureOr<List<InstalledApp>>
        >
    with
        $FutureModifier<List<InstalledApp>>,
        $FutureProvider<List<InstalledApp>> {
  /// Kept for the life of the app: asking costs a walk over hundreds of
  /// shortcuts or a round trip to the package manager. Asked again after any
  /// package changes.
  InstalledAppsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'installedAppsProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$installedAppsHash();

  @$internal
  @override
  $FutureProviderElement<List<InstalledApp>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<InstalledApp>> create(Ref ref) {
    return installedApps(ref);
  }
}

String _$installedAppsHash() => r'ed4a78281e7ffb328de0103ff8935dac583f7609';

/// Watched by the screens that list apps: what the engine already blocks as
/// installed after the switch went on is blocked and marked in the list too.

@ProviderFor(newAppsIntake)
final newAppsIntakeProvider = NewAppsIntakeProvider._();

/// Watched by the screens that list apps: what the engine already blocks as
/// installed after the switch went on is blocked and marked in the list too.

final class NewAppsIntakeProvider extends $FunctionalProvider<void, void, void>
    with $Provider<void> {
  /// Watched by the screens that list apps: what the engine already blocks as
  /// installed after the switch went on is blocked and marked in the list too.
  NewAppsIntakeProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'newAppsIntakeProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$newAppsIntakeHash();

  @$internal
  @override
  $ProviderElement<void> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  void create(Ref ref) {
    return newAppsIntake(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$newAppsIntakeHash() => r'bc9e40df8be5bf0c4438e196d8f9665374f90ac5';

/// Takes the pauses the Android service gave from its notification into the
/// settings, and then tells the service it need not keep them: from there on
/// the config carries them, and a block given back here holds.

@ProviderFor(AppsLetThroughIntake)
final appsLetThroughIntakeProvider = AppsLetThroughIntakeProvider._();

/// Takes the pauses the Android service gave from its notification into the
/// settings, and then tells the service it need not keep them: from there on
/// the config carries them, and a block given back here holds.
final class AppsLetThroughIntakeProvider
    extends $NotifierProvider<AppsLetThroughIntake, void> {
  /// Takes the pauses the Android service gave from its notification into the
  /// settings, and then tells the service it need not keep them: from there on
  /// the config carries them, and a block given back here holds.
  AppsLetThroughIntakeProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'appsLetThroughIntakeProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$appsLetThroughIntakeHash();

  @$internal
  @override
  AppsLetThroughIntake create() => AppsLetThroughIntake();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$appsLetThroughIntakeHash() =>
    r'53ea260b2d4016969dab37b1822aaafb722adcae';

/// Takes the pauses the Android service gave from its notification into the
/// settings, and then tells the service it need not keep them: from there on
/// the config carries them, and a block given back here holds.

abstract class _$AppsLetThroughIntake extends $Notifier<void> {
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

/// Started by the first cached list or icon and kept: the system tells only
/// those listening at the time.

@ProviderFor(packageChanges)
final packageChangesProvider = PackageChangesProvider._();

/// Started by the first cached list or icon and kept: the system tells only
/// those listening at the time.

final class PackageChangesProvider
    extends
        $FunctionalProvider<
          AsyncValue<PackageChange>,
          PackageChange,
          Stream<PackageChange>
        >
    with $FutureModifier<PackageChange>, $StreamProvider<PackageChange> {
  /// Started by the first cached list or icon and kept: the system tells only
  /// those listening at the time.
  PackageChangesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'packageChangesProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$packageChangesHash();

  @$internal
  @override
  $StreamProviderElement<PackageChange> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<PackageChange> create(Ref ref) {
    return packageChanges(ref);
  }
}

String _$packageChangesHash() => r'379d300ca1cefb71a261d839d42c4189c8461a5f';

/// The store costs a call to the system per package, so it is asked only of
/// what the tunnel carries, anew whenever the suggestions open.

@ProviderFor(bypassCandidates)
final bypassCandidatesProvider = BypassCandidatesProvider._();

/// The store costs a call to the system per package, so it is asked only of
/// what the tunnel carries, anew whenever the suggestions open.

final class BypassCandidatesProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<BypassCandidate>>,
          List<BypassCandidate>,
          FutureOr<List<BypassCandidate>>
        >
    with
        $FutureModifier<List<BypassCandidate>>,
        $FutureProvider<List<BypassCandidate>> {
  /// The store costs a call to the system per package, so it is asked only of
  /// what the tunnel carries, anew whenever the suggestions open.
  BypassCandidatesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'bypassCandidatesProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$bypassCandidatesHash();

  @$internal
  @override
  $FutureProviderElement<List<BypassCandidate>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<BypassCandidate>> create(Ref ref) {
    return bypassCandidates(ref);
  }
}

String _$bypassCandidatesHash() => r'b244f03f0841de01a16a04688b8140f7be559c87';

@ProviderFor(browserCatalog)
final browserCatalogProvider = BrowserCatalogProvider._();

final class BrowserCatalogProvider
    extends $FunctionalProvider<BrowserCatalog, BrowserCatalog, BrowserCatalog>
    with $Provider<BrowserCatalog> {
  BrowserCatalogProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'browserCatalogProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$browserCatalogHash();

  @$internal
  @override
  $ProviderElement<BrowserCatalog> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  BrowserCatalog create(Ref ref) {
    return browserCatalog(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(BrowserCatalog value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<BrowserCatalog>(value),
    );
  }
}

String _$browserCatalogHash() => r'2a187c2d82f3180c5d83bfc5d650b328968d8b42';

/// Asked again after any package changes, and on the next visit. Null where
/// the system would not say.

@ProviderFor(browsers)
final browsersProvider = BrowsersProvider._();

/// Asked again after any package changes, and on the next visit. Null where
/// the system would not say.

final class BrowsersProvider
    extends
        $FunctionalProvider<
          AsyncValue<Browsers?>,
          Browsers?,
          FutureOr<Browsers?>
        >
    with $FutureModifier<Browsers?>, $FutureProvider<Browsers?> {
  /// Asked again after any package changes, and on the next visit. Null where
  /// the system would not say.
  BrowsersProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'browsersProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$browsersHash();

  @$internal
  @override
  $FutureProviderElement<Browsers?> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<Browsers?> create(Ref ref) {
    return browsers(ref);
  }
}

String _$browsersHash() => r'199790b8b1dab133dfccf5cf2394c0e913a9f93a';

/// Not kept alive: stale the moment it is read. Empty without a service.

@ProviderFor(runningPrograms)
final runningProgramsProvider = RunningProgramsProvider._();

/// Not kept alive: stale the moment it is read. Empty without a service.

final class RunningProgramsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<InstalledApp>>,
          List<InstalledApp>,
          FutureOr<List<InstalledApp>>
        >
    with
        $FutureModifier<List<InstalledApp>>,
        $FutureProvider<List<InstalledApp>> {
  /// Not kept alive: stale the moment it is read. Empty without a service.
  RunningProgramsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'runningProgramsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$runningProgramsHash();

  @$internal
  @override
  $FutureProviderElement<List<InstalledApp>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<InstalledApp>> create(Ref ref) {
    return runningPrograms(ref);
  }
}

String _$runningProgramsHash() => r'cb1a359d4b7774cdbcb715192b62a720f252a703';

@ProviderFor(programFiles)
final programFilesProvider = ProgramFilesProvider._();

final class ProgramFilesProvider
    extends $FunctionalProvider<ProgramFiles, ProgramFiles, ProgramFiles>
    with $Provider<ProgramFiles> {
  ProgramFilesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'programFilesProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$programFilesHash();

  @$internal
  @override
  $ProviderElement<ProgramFiles> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ProgramFiles create(Ref ref) {
    return programFiles(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ProgramFiles value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ProgramFiles>(value),
    );
  }
}

String _$programFilesHash() => r'7c6cddfb785a2f1d94929fdeb08c535cdff46f6d';

/// Asked only of a chosen program the driver could not apply.

@ProviderFor(programReplacement)
final programReplacementProvider = ProgramReplacementFamily._();

/// Asked only of a chosen program the driver could not apply.

final class ProgramReplacementProvider
    extends $FunctionalProvider<AsyncValue<String?>, String?, FutureOr<String?>>
    with $FutureModifier<String?>, $FutureProvider<String?> {
  /// Asked only of a chosen program the driver could not apply.
  ProgramReplacementProvider._({
    required ProgramReplacementFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'programReplacementProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$programReplacementHash();

  @override
  String toString() {
    return r'programReplacementProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<String?> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<String?> create(Ref ref) {
    final argument = this.argument as String;
    return programReplacement(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is ProgramReplacementProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$programReplacementHash() =>
    r'91fca918d536e98148e54f6af82dd41ffa8aad12';

/// Asked only of a chosen program the driver could not apply.

final class ProgramReplacementFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<String?>, String> {
  ProgramReplacementFamily._()
    : super(
        retry: null,
        name: r'programReplacementProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Asked only of a chosen program the driver could not apply.

  ProgramReplacementProvider call(String path) =>
      ProgramReplacementProvider._(argument: path, from: this);

  @override
  String toString() => r'programReplacementProvider';
}

/// Keyed by [programKey]. An unknown path is absent.

@ProviderFor(installedNames)
final installedNamesProvider = InstalledNamesProvider._();

/// Keyed by [programKey]. An unknown path is absent.

final class InstalledNamesProvider
    extends
        $FunctionalProvider<
          Map<String, String>,
          Map<String, String>,
          Map<String, String>
        >
    with $Provider<Map<String, String>> {
  /// Keyed by [programKey]. An unknown path is absent.
  InstalledNamesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'installedNamesProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$installedNamesHash();

  @$internal
  @override
  $ProviderElement<Map<String, String>> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  Map<String, String> create(Ref ref) {
    return installedNames(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Map<String, String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Map<String, String>>(value),
    );
  }
}

String _$installedNamesHash() => r'ae8c39151876db904e19524d0797c32c20cd2e68';

/// The app's own page on Android, its file in the file manager on a desktop.

@ProviderFor(appShower)
final appShowerProvider = AppShowerProvider._();

/// The app's own page on Android, its file in the file manager on a desktop.

final class AppShowerProvider
    extends $FunctionalProvider<AppShower, AppShower, AppShower>
    with $Provider<AppShower> {
  /// The app's own page on Android, its file in the file manager on a desktop.
  AppShowerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'appShowerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$appShowerHash();

  @$internal
  @override
  $ProviderElement<AppShower> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  AppShower create(Ref ref) {
    return appShower(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AppShower value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AppShower>(value),
    );
  }
}

String _$appShowerHash() => r'7cf5aa62a0704539ce1e20615839e1c679ad011a';

/// Cached for the life of the app: `Image.memory` decodes anew unless handed
/// the same instance. Asked again when its package changes.

@ProviderFor(appIcon)
final appIconProvider = AppIconFamily._();

/// Cached for the life of the app: `Image.memory` decodes anew unless handed
/// the same instance. Asked again when its package changes.

final class AppIconProvider
    extends
        $FunctionalProvider<
          AsyncValue<Uint8List?>,
          Uint8List?,
          FutureOr<Uint8List?>
        >
    with $FutureModifier<Uint8List?>, $FutureProvider<Uint8List?> {
  /// Cached for the life of the app: `Image.memory` decodes anew unless handed
  /// the same instance. Asked again when its package changes.
  AppIconProvider._({
    required AppIconFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'appIconProvider',
         isAutoDispose: false,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$appIconHash();

  @override
  String toString() {
    return r'appIconProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<Uint8List?> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<Uint8List?> create(Ref ref) {
    final argument = this.argument as String;
    return appIcon(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is AppIconProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$appIconHash() => r'2d4937021c7be2cd320801d507513aece5a8a4f2';

/// Cached for the life of the app: `Image.memory` decodes anew unless handed
/// the same instance. Asked again when its package changes.

final class AppIconFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<Uint8List?>, String> {
  AppIconFamily._()
    : super(
        retry: null,
        name: r'appIconProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: false,
      );

  /// Cached for the life of the app: `Image.memory` decodes anew unless handed
  /// the same instance. Asked again when its package changes.

  AppIconProvider call(String packageName) =>
      AppIconProvider._(argument: packageName, from: this);

  @override
  String toString() => r'appIconProvider';
}

/// Remembered, unlike the rest of the menu.

@ProviderFor(ShowSystemApps)
final showSystemAppsProvider = ShowSystemAppsProvider._();

/// Remembered, unlike the rest of the menu.
final class ShowSystemAppsProvider
    extends $NotifierProvider<ShowSystemApps, bool> {
  /// Remembered, unlike the rest of the menu.
  ShowSystemAppsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'showSystemAppsProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$showSystemAppsHash();

  @$internal
  @override
  ShowSystemApps create() => ShowSystemApps();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$showSystemAppsHash() => r'42c84c8dc1e290eed4c92eabbdd281876bb5d625';

/// Remembered, unlike the rest of the menu.

abstract class _$ShowSystemApps extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Remembered: a preference about reading, not a filter.

@ProviderFor(AppsViewController)
final appsViewControllerProvider = AppsViewControllerProvider._();

/// Remembered: a preference about reading, not a filter.
final class AppsViewControllerProvider
    extends $NotifierProvider<AppsViewController, AppsView> {
  /// Remembered: a preference about reading, not a filter.
  AppsViewControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'appsViewControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$appsViewControllerHash();

  @$internal
  @override
  AppsViewController create() => AppsViewController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AppsView value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AppsView>(value),
    );
  }
}

String _$appsViewControllerHash() =>
    r'814e1a8212cc50f9815a118cab49564def940150';

/// Remembered: a preference about reading, not a filter.

abstract class _$AppsViewController extends $Notifier<AppsView> {
  AppsView build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AppsView, AppsView>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AppsView, AppsView>,
              AppsView,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// [sharedUidGroups] of what is installed, empty until the list is read.

@ProviderFor(uidGroups)
final uidGroupsProvider = UidGroupsProvider._();

/// [sharedUidGroups] of what is installed, empty until the list is read.

final class UidGroupsProvider
    extends
        $FunctionalProvider<
          Map<String, List<InstalledApp>>,
          Map<String, List<InstalledApp>>,
          Map<String, List<InstalledApp>>
        >
    with $Provider<Map<String, List<InstalledApp>>> {
  /// [sharedUidGroups] of what is installed, empty until the list is read.
  UidGroupsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'uidGroupsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$uidGroupsHash();

  @$internal
  @override
  $ProviderElement<Map<String, List<InstalledApp>>> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  Map<String, List<InstalledApp>> create(Ref ref) {
    return uidGroups(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Map<String, List<InstalledApp>> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Map<String, List<InstalledApp>>>(
        value,
      ),
    );
  }
}

String _$uidGroupsHash() => r'562076ae2acfb9556154ae62d9e229e8dc9e9987';

/// Whether a listed application was installed since the live session's
/// interface was built.

@ProviderFor(AppsBehindController)
final appsBehindControllerProvider = AppsBehindControllerProvider._();

/// Whether a listed application was installed since the live session's
/// interface was built.
final class AppsBehindControllerProvider
    extends $NotifierProvider<AppsBehindController, bool> {
  /// Whether a listed application was installed since the live session's
  /// interface was built.
  AppsBehindControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'appsBehindControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$appsBehindControllerHash();

  @$internal
  @override
  AppsBehindController create() => AppsBehindController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$appsBehindControllerHash() =>
    r'5c783f6f8db5e34644312ad7be541465a847fd2d';

/// Whether a listed application was installed since the live session's
/// interface was built.

abstract class _$AppsBehindController extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
