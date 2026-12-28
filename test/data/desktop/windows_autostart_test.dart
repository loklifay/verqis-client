import 'dart:io';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/data/desktop/windows_autostart.dart';
import 'package:flutter_test/flutter_test.dart';

/// Refuses the first [refusals] writes, as a registry briefly out of reach.
/// [command] is what the entry starts.
final class _FlakyAutostart implements Autostart {
  _FlakyAutostart({this.refusals = 0});

  int refusals;
  String? command;

  @override
  bool get isEnabled => command != null;

  @override
  bool get startsMinimized => command?.endsWith(trayArgument) ?? false;

  @override
  bool setEnabled({required bool enabled, bool minimized = true}) {
    if (refusals > 0) {
      refusals--;
      return false;
    }
    command = enabled ? _command(_installed, minimized: minimized) : null;
    return true;
  }
}

/// Refuses every write, as a settings document out of reach.
final class _RefusingStore extends InMemorySharedPreferencesAsync {
  _RefusingStore() : super.empty();

  @override
  Future<bool> setString(
    String key,
    String value,
    SharedPreferencesOptions options,
  ) => throw const FileSystemException('The settings document was not written');
}

const String _installed = r'C:\Program Files\Verqis\verqis_client.exe';
const String _portable = r'D:\Downloads\Verqis\verqis_client.exe';

String _command(String executable, {required bool minimized}) =>
    minimized ? '"$executable" $trayArgument' : '"$executable"';

void main() {
  test('an entry turned off in Task Manager starts nothing', () {
    expect(startupApproved(null), isTrue);
    expect(startupApproved(Uint8List(0)), isTrue);
    expect(startupApproved(Uint8List.fromList([2, 0, 0, 0])), isTrue);
    expect(startupApproved(Uint8List.fromList([6, 0, 0, 0])), isTrue);
    expect(startupApproved(Uint8List.fromList([3, 0, 0, 0, 9])), isFalse);
    expect(startupApproved(Uint8List.fromList([7, 0, 0, 0, 9])), isFalse);
  });

  group('the autostart an installation asked for', () {
    bool isNew({
      String? request = '0.1.3',
      String? requester = 'anna',
      String account = 'anna',
      String? seeded,
    }) => autostartRequestIsNew(
      request: request,
      requester: requester,
      account: account,
      seeded: seeded,
    );

    test('a request nothing has read yet is new', () {
      expect(isNew(), isTrue);
    });

    test('the same request twice is acted on once', () {
      expect(isNew(seeded: '0.1.3'), isFalse);
    });

    test('the next installation asks again', () {
      expect(isNew(request: '0.1.4', seeded: '0.1.3'), isTrue);
    });

    test('the same version installed again asks again', () {
      expect(
        isNew(
          request: '0.1.3 03.12.2026 14:05:09',
          seeded: '0.1.3 01.12.2026 09:41:27',
        ),
        isTrue,
      );
    });

    test('an installation that asked for nothing leaves nothing to do', () {
      expect(isNew(request: ''), isFalse);
      expect(isNew(request: '', seeded: '0.1.3'), isFalse);
      expect(isNew(request: null, seeded: '0.1.3'), isFalse);
    });

    test('another account finds a request that is not its own', () {
      expect(isNew(account: 'boris'), isFalse);
    });

    test('the account is matched the way Windows matches it', () {
      expect(isNew(requester: 'Anna', account: 'ANNA'), isTrue);
    });

    test('a request that names nobody is not acted on', () {
      expect(isNew(requester: ''), isFalse);
      expect(isNew(requester: null), isFalse);
    });
  });

  group('the first launch after the installer', () {
    test('comes up in the tray when autostart was asked for', () {
      expect(startsInTray(<String>['$installerAutostartArgument=1']), isTrue);
    });

    test('opens the window when it was not', () {
      expect(startsInTray(<String>['$installerAutostartArgument=0']), isFalse);
      expect(startsInTray(const <String>[]), isFalse);
    });

    test('the autostart entry keeps its own way into the tray', () {
      expect(startsInTray(<String>[trayArgument]), isTrue);
    });
  });

  group('acting on the request', () {
    late SharedPreferencesWithCache preferences;

    setUp(() async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      preferences = await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(
          allowList: <String>{autostartSeedKey},
        ),
      );
    });

    test('a refused write leaves the request for the next launch', () async {
      final autostart = _FlakyAutostart(refusals: 1);

      await actOnAutostartRequest('0.1.3', preferences, autostart);
      expect(autostart.isEnabled, isFalse);
      expect(preferences.getString(autostartSeedKey), isNull);

      await actOnAutostartRequest('0.1.3', preferences, autostart);
      expect(autostart.command, _command(_installed, minimized: true));
      expect(preferences.getString(autostartSeedKey), '0.1.3');
    });

    test('a mark the settings refuse leaves the entry standing and the '
        'request for the next launch', () async {
      Future<SharedPreferencesWithCache> open() =>
          SharedPreferencesWithCache.create(
            cacheOptions: const SharedPreferencesWithCacheOptions(
              allowList: <String>{autostartSeedKey},
            ),
          );
      SharedPreferencesAsyncPlatform.instance = _RefusingStore();
      final refusing = await open();
      final autostart = _FlakyAutostart();

      await actOnAutostartRequest('0.1.3', refusing, autostart);
      expect(autostart.command, _command(_installed, minimized: true));
      expect(refusing.getString(autostartSeedKey), isNull);

      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      final restored = await open();
      await actOnAutostartRequest('0.1.3', restored, autostart);
      expect(restored.getString(autostartSeedKey), '0.1.3');
    });

    test('an entry left by another copy is pointed at this one, keeping its '
        'choice of the window', () async {
      final autostart = _FlakyAutostart()
        ..command = _command(_portable, minimized: false);

      await actOnAutostartRequest('0.1.3', preferences, autostart);

      expect(autostart.command, _command(_installed, minimized: false));
      expect(preferences.getString(autostartSeedKey), '0.1.3');
    });

    test('an entry left by another copy that could not be replaced leaves '
        'the request for the next launch', () async {
      final autostart = _FlakyAutostart(refusals: 1)
        ..command = _command(_portable, minimized: true);

      await actOnAutostartRequest('0.1.3', preferences, autostart);

      expect(autostart.command, _command(_portable, minimized: true));
      expect(preferences.getString(autostartSeedKey), isNull);
    });
  });
}
