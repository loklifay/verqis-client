import 'dart:async';

import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/app/version.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/update/update_download.dart';
import 'package:verqis_client/data/update/update_installer.dart';
import 'package:verqis_client/data/update/update_source.dart';
import 'package:verqis_client/domain/update/release_version.dart';
import 'package:verqis_client/domain/update/retraction.dart';
import 'package:verqis_client/domain/update/update_release.dart';
import 'package:verqis_client/features/settings/update_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

final ReleaseVersion _running = ReleaseVersion.parse(appRelease)!;

UpdateRelease _release(
  ReleaseVersion version, {
  DateTime? signed,
  Map<ReleaseVersion, RetractionReason> retracted = const {},
}) => UpdateRelease(
  version: version,
  signed: signed ?? DateTime.utc(2026, 11, 7),
  assets: {
    'test': UpdateAsset(
      name: 'verqis.apk',
      url: Uri.parse('https://example.org/verqis.apk'),
      sha256: 'a' * 64,
      size: 1,
    ),
  },
  manifest: '{}',
  signature: '',
  retracted: retracted,
);

final ReleaseVersion _next = ReleaseVersion(
  _running.year,
  _running.month,
  _running.day,
  _running.build + 1,
);

final class _Source implements UpdateSource {
  Result<UpdateRelease?> answer = const Result.success(null);
  int asked = 0;

  @override
  Future<Result<UpdateRelease?>> latest() async {
    asked++;
    return answer;
  }
}

final class _Installer implements UpdateInstaller {
  Result<void> answer = const Result.success(null);
  final List<ReleaseVersion> installed = [];

  /// False is an installer that cannot tell yet, as Windows before the
  /// service has answered.
  bool knows = true;
  final StreamController<void> learning = StreamController<void>.broadcast();

  Future<void>? held;

  @override
  bool? offers(UpdateRelease release) =>
      knows ? release.assets.containsKey('test') : null;

  @override
  Stream<void> get learned => learning.stream;

  @override
  Future<Result<void>> install(
    UpdateRelease release, {
    required UpdateProgress onProgress,
  }) async {
    onProgress(1, 2);
    installed.add(release.version);
    await held;
    return answer;
  }

  int arrivals = 0;

  @override
  Future<void> arrived() async => arrivals++;
}

void main() {
  late _Source source;
  late _Installer installer;

  Future<ProviderContainer> build({
    Map<String, Object> stored = const {},
  }) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.withData(stored);
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        updateSourceProvider.overrideWithValue(source),
        updateInstallerProvider.overrideWithValue(installer),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  setUp(() {
    source = _Source();
    installer = _Installer();
  });

  test('a later release is offered, and the running one is not', () async {
    final container = await build();
    final controller = container.read(updateControllerProvider.notifier);

    source.answer = Result.success(_release(_next));
    await controller.check();
    expect(
      (container.read(
        updateControllerProvider,
      ) as UpdateAvailable).release.version,
      _next,
    );

    source.answer = Result.success(_release(_running));
    await controller.check();
    expect(container.read(updateControllerProvider), isA<UpdateCurrent>());
  });

  test('a release found before the installer can tell is offered once it '
      'can, without a second look', () async {
    final container = await build();
    installer.knows = false;
    source.answer = Result.success(_release(_next));

    await container.read(updateControllerProvider.notifier).check();
    expect(container.read(updateControllerProvider), isA<UpdateAwaiting>());

    installer.knows = true;
    installer.learning.add(null);
    await Future<void>.delayed(Duration.zero);

    expect(
      (container.read(
        updateControllerProvider,
      ) as UpdateAvailable).release.version,
      _next,
    );
    expect(source.asked, 1);
  });

  group('a release waiting for the installer to tell', () {
    test('does not hold back the next look, nor what it says of this '
        'one', () async {
      final container = await build();
      final controller = container.read(updateControllerProvider.notifier);
      installer.knows = false;
      source.answer = Result.success(_release(_next));
      await controller.check();

      final newest = ReleaseVersion(
        _next.year,
        _next.month,
        _next.day,
        _next.build + 1,
      );
      source.answer = Result.success(
        _release(
          newest,
          signed: DateTime.utc(2026, 11, 8),
          retracted: {_running: RetractionReason.security},
        ),
      );
      await controller.check();

      expect(
        container.read(retractionControllerProvider),
        RetractionReason.security,
      );
      expect(container.read(updateControllerProvider), isA<UpdateAwaiting>());

      installer.knows = true;
      installer.learning.add(null);
      await Future<void>.delayed(Duration.zero);

      expect(container.read(updateControllerProvider).offered?.version, newest);
    });

    test('outlives a look that failed', () async {
      final container = await build();
      final controller = container.read(updateControllerProvider.notifier);
      installer.knows = false;
      source.answer = Result.success(_release(_next));
      await controller.check();

      source.answer = const Result.failure(
        UpdateFailure(UpdateFailureReason.unreachable),
      );
      await controller.check();
      expect(source.asked, 2);

      installer.knows = true;
      installer.learning.add(null);
      await Future<void>.delayed(Duration.zero);

      expect(container.read(updateControllerProvider).offered?.version, _next);
    });
  });

  test('a release already offered outlives a later look that failed', () async {
    final container = await build();
    final controller = container.read(updateControllerProvider.notifier);
    source.answer = Result.success(_release(_next));
    await controller.check();

    source.answer = const Result.failure(
      UpdateFailure(UpdateFailureReason.unreachable),
    );
    await controller.check();

    final state = container.read(updateControllerProvider) as UpdateFailed;
    expect(state.failure, const UpdateFailure(UpdateFailureReason.unreachable));
    expect(state.offered?.version, _next);
  });

  test('a failed look says why', () async {
    final container = await build();
    source.answer = const Result.failure(
      UpdateFailure(UpdateFailureReason.unsigned),
    );

    await container.read(updateControllerProvider.notifier).check();

    expect(
      (container.read(updateControllerProvider) as UpdateFailed).failure,
      const UpdateFailure(UpdateFailureReason.unsigned),
    );
  });

  test('a manifest signed before one already seen is not believed', () async {
    final container = await build();
    final controller = container.read(updateControllerProvider.notifier);
    source.answer = Result.success(
      _release(_next, signed: DateTime.utc(2027, 1, 1)),
    );
    await controller.check();

    source.answer = Result.success(
      _release(_next, signed: DateTime.utc(2026, 12, 1)),
    );
    await controller.check();

    expect(
      (container.read(updateControllerProvider) as UpdateFailed).failure,
      const UpdateFailure(UpdateFailureReason.stale),
    );
  });

  test('an install hands the release over and remembers it', () async {
    final container = await build();
    final controller = container.read(updateControllerProvider.notifier);
    source.answer = Result.success(_release(_next));
    await controller.check();

    await controller.install();

    expect(installer.installed, [_next]);
    expect(container.read(updateControllerProvider), isA<UpdateHandedOver>());
    expect(
      container.read(sharedPreferencesProvider).getString(updatePendingKey),
      _next.toString(),
    );
  });

  test('an install that failed can be tried again without a look', () async {
    final container = await build();
    final controller = container.read(updateControllerProvider.notifier);
    source.answer = Result.success(_release(_next));
    await controller.check();
    installer.answer = const Result.failure(
      UpdateFailure(UpdateFailureReason.cancelled),
    );

    await controller.install();
    installer.answer = const Result.success(null);
    await controller.install();

    expect(installer.installed, [_next, _next]);
    expect(source.asked, 1);
  });

  test('the start after an install says whether it arrived', () async {
    final arrived = await build(
      stored: {updatePendingKey: _running.toString()},
    );
    expect(arrived.read(updateControllerProvider.notifier).start(), (
      promised: _running,
      arrived: true,
    ));
    expect(installer.arrivals, 1);

    final missed = await build(stored: {updatePendingKey: _next.toString()});
    expect(missed.read(updateControllerProvider.notifier).start(), (
      promised: _next,
      arrived: false,
    ));
    expect(installer.arrivals, 1, reason: 'a release that did not arrive');
  });

  test('the daily look waits for its day', () async {
    final checkedNow = await build(
      stored: {updateCheckedAtKey: DateTime.now().millisecondsSinceEpoch},
    );
    checkedNow.read(updateControllerProvider.notifier).start();
    await pumpEventQueue();
    expect(source.asked, 0);

    final due = await build();
    due.read(updateControllerProvider.notifier).start();
    await pumpEventQueue();
    expect(source.asked, 1);
  });

  group('a withdrawn release', () {
    test(
      'is learned from the latest manifest and kept past a restart',
      () async {
        source.answer = Result.success(
          _release(_next, retracted: {_running: RetractionReason.security}),
        );
        final container = await build();
        await container.read(updateControllerProvider.notifier).check();

        expect(
          container.read(retractionControllerProvider),
          RetractionReason.security,
        );
        final stored = container
            .read(sharedPreferencesProvider)
            .getString('update.retracted');
        final restarted = await build(stored: {'update.retracted': stored!});
        expect(
          restarted.read(retractionControllerProvider),
          RetractionReason.security,
        );
      },
    );

    test('is looked for with the switch off, which offers nothing', () async {
      source.answer = Result.success(
        _release(_next, retracted: {_running: RetractionReason.data}),
      );
      final container = await build(stored: {updateAutoCheckKey: false});
      container.read(updateControllerProvider.notifier).start();
      await pumpEventQueue();

      expect(source.asked, 1);
      expect(container.read(updateControllerProvider), isA<UpdateIdle>());
      expect(
        container.read(retractionControllerProvider),
        RetractionReason.data,
      );
    });

    test('is looked for where nothing installs updates', () async {
      source.answer = Result.success(
        _release(_next, retracted: {_running: RetractionReason.connection}),
      );
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      final preferences = await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(
          allowList: appPreferenceKeys,
        ),
      );
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          updateSourceProvider.overrideWithValue(source),
          updateInstallerProvider.overrideWithValue(null),
        ],
      );
      addTearDown(container.dispose);
      container.read(updateControllerProvider.notifier).start();
      await pumpEventQueue();

      expect(
        container.read(retractionControllerProvider),
        RetractionReason.connection,
      );
    });

    group('that was offered and not installed', () {
      late ProviderContainer container;
      late UpdateController controller;

      setUp(() async {
        container = await build(stored: {updateAutoCheckKey: false});
        controller = container.read(updateControllerProvider.notifier);
        source.answer = Result.success(_release(_next));
      });

      Future<void> withdrawn() async {
        source.answer = Result.success(
          _release(
            ReleaseVersion(_next.year, _next.month, _next.day, _next.build + 1),
            signed: DateTime.utc(2026, 11, 8),
            retracted: {_next: RetractionReason.security},
          ),
        );
        await container
            .read(sharedPreferencesProvider)
            .remove(updateCheckedAtKey);
        controller.start();
        await pumpEventQueue();
      }

      test('is taken back, and nothing is offered in its place', () async {
        await controller.check();

        await withdrawn();

        expect(container.read(updateControllerProvider), isA<UpdateIdle>());
        await controller.install();
        expect(installer.installed, isEmpty);
      });

      test('is not tried again after a cancelled install', () async {
        await controller.check();
        installer.answer = const Result.failure(
          UpdateFailure(UpdateFailureReason.cancelled),
        );
        await controller.install();

        await withdrawn();
        await controller.install();

        expect(installer.installed, [_next]);
      });

      test('is not offered again by an install it caught halfway', () async {
        await controller.check();
        final cancelled = Completer<void>();
        installer
          ..held = cancelled.future
          ..answer = const Result.failure(
            UpdateFailure(UpdateFailureReason.cancelled),
          );
        final install = controller.install();
        await pumpEventQueue();

        await withdrawn();
        expect(
          container.read(updateControllerProvider),
          isA<UpdateInstalling>(),
        );
        cancelled.complete();
        await install;

        expect(
          container.read(updateControllerProvider),
          isA<UpdateFailed>().having(
            (state) => state.offered,
            'offered',
            isNull,
          ),
        );
      });

      test('no longer waits for the installer to tell', () async {
        installer.knows = false;
        await controller.check();

        await withdrawn();
        installer.knows = true;
        installer.learning.add(null);
        await pumpEventQueue();

        expect(container.read(updateControllerProvider), isA<UpdateIdle>());
      });

      test('stays offered when the look fails', () async {
        await controller.check();

        source.answer = const Result.failure(
          UpdateFailure(UpdateFailureReason.unreachable),
        );
        await container
            .read(sharedPreferencesProvider)
            .remove(updateCheckedAtKey);
        controller.start();
        await pumpEventQueue();

        expect(source.asked, 2);
        expect(
          container.read(updateControllerProvider).offered?.version,
          _next,
        );
      });
    });

    test('stands until a later manifest leaves it out', () async {
      final container = await build();
      final controller = container.read(updateControllerProvider.notifier);
      source.answer = Result.success(
        _release(
          _next,
          signed: DateTime.utc(2027, 1, 2),
          retracted: {_running: RetractionReason.security},
        ),
      );
      await controller.check();

      source.answer = Result.success(
        _release(_next, signed: DateTime.utc(2027, 1, 1)),
      );
      await controller.check();
      expect(
        container.read(retractionControllerProvider),
        RetractionReason.security,
        reason: 'an older manifest is not believed',
      );

      source.answer = Result.success(
        _release(_next, signed: DateTime.utc(2027, 1, 3)),
      );
      await controller.check();
      expect(container.read(retractionControllerProvider), isNull);
    });

    test('of another version says nothing of this one', () async {
      source.answer = Result.success(
        _release(
          _next,
          retracted: {
            const ReleaseVersion(2020, 1, 1, 0): RetractionReason.security,
          },
        ),
      );
      final container = await build();
      await container.read(updateControllerProvider.notifier).check();

      expect(container.read(retractionControllerProvider), isNull);
    });
  });
}
