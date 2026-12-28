import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/traffic/app_way.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';

void main() {
  const device = DevicePolicy();

  AppWayEdit edit(
    Set<String> apps,
    AppWay way, {
    bool onDesktop = false,
    Map<String, Set<String>> companions = const {},
  }) => (apps: apps, way: way, onDesktop: onDesktop, companions: companions);

  SessionApps only(List<String> packages, {bool enabled = true}) => SessionApps(
    appsEnabled: enabled,
    appsMode: AppsMode.onlyListed,
    appPackages: packages,
  );

  SessionApps except(List<String> packages) => SessionApps(
    appsEnabled: true,
    appsMode: AppsMode.allExceptListed,
    appPackages: packages,
  );

  group('one way under lists that mean the opposite', () {
    test('through the tunnel adds to «only these» and leaves «all except»', () {
      final including = appWayChange(
        only(['mail']),
        device,
        edit({'mail', 'chat'}, AppWay.tunnel),
      );
      final excluding = appWayChange(
        except(['mail', 'music']),
        device,
        edit({'mail', 'chat'}, AppWay.tunnel),
      );

      expect(including.added, ['chat']);
      expect(including.after.appPackages, ['mail', 'chat']);
      expect(excluding.removed, [(index: 0, app: 'mail')]);
      expect(excluding.after.appPackages, ['music']);
    });

    test('past the tunnel does the reverse', () {
      final including = appWayChange(
        only(['mail', 'music']),
        device,
        edit({'mail', 'chat'}, AppWay.past),
      );
      final excluding = appWayChange(
        except(['mail']),
        device,
        edit({'mail', 'chat'}, AppWay.past),
      );

      expect(including.after.appPackages, ['music']);
      expect(excluding.after.appPackages, ['mail', 'chat']);
    });

    test('a list that already sends them so is left as it is', () {
      final apps = only(['mail']);

      final change = appWayChange(apps, device, edit({'mail'}, AppWay.tunnel));

      expect(change.changes, isFalse);
      expect(change.after, same(apps));
    });

    test('the switch, the mode and the other platform\'s list stay', () {
      final change = appWayChange(
        const SessionApps(
          appsMode: AppsMode.onlyListed,
          appPackages: ['mail'],
          appPaths: ['/usr/bin/mail'],
          strictSplitTunnel: false,
        ),
        device,
        edit({'chat'}, AppWay.tunnel),
      );

      expect(change.inForce, isFalse);
      expect(change.after.appsEnabled, isFalse);
      expect(change.after.appsMode, AppsMode.onlyListed);
      expect(change.after.appPaths, ['/usr/bin/mail']);
      expect(change.after.strictSplitTunnel, isFalse);
    });
  });

  group('a list left with nothing or given its first app', () {
    test('an emptied «only these» turns everything round', () {
      final change = appWayChange(
        only(['mail']),
        device,
        edit({'mail'}, AppWay.past),
      );

      expect(change.empties, isTrue);
      expect(change.reverses, isTrue);
    });

    test('an emptied «all except» only empties', () {
      final change = appWayChange(
        except(['mail']),
        device,
        edit({'mail'}, AppWay.tunnel),
      );

      expect(change.empties, isTrue);
      expect(change.reverses, isFalse);
    });

    test('apps the session does not act on do not keep a list alive', () {
      const held = DevicePolicy(
        blockedAppPackages: ['bank'],
        appGroups: [AppGroup(id: 'g', name: 'Games', enabled: false)],
        appGroupOf: {'game': 'g'},
      );

      final change = appWayChange(
        only(['bank', 'game', 'mail']),
        held,
        edit({'mail'}, AppWay.past),
      );

      expect(change.reverses, isTrue);
      expect(change.after.appPackages, ['bank', 'game']);
    });

    test('the first app on «only these» leaves the rest outside', () {
      final first = appWayChange(
        only([]),
        device,
        edit({'mail'}, AppWay.tunnel),
      );
      final second = appWayChange(
        only(['mail']),
        device,
        edit({'chat'}, AppWay.tunnel),
      );
      final off = appWayChange(
        only([], enabled: false),
        device,
        edit({'mail'}, AppWay.tunnel),
      );

      expect(first.narrows, isTrue);
      expect(second.narrows, isFalse);
      expect(off.narrows, isFalse);
    });
  });

  group('what decides over the list', () {
    const device = DevicePolicy(
      blockedAppPackages: ['bank'],
      blockedAppPaths: [r'C:\Bank\bank.exe'],
      appGroups: [
        AppGroup(id: 'off', name: 'Games', enabled: false),
        AppGroup(id: 'on', name: 'Work'),
      ],
      appGroupOf: {'game': 'off', 'mail': 'on'},
    );

    test('blocked apps and those of a group that is off are set apart', () {
      final apps = movableApps(
        const ['bank', 'game', 'mail', 'chat'],
        device,
        onDesktop: false,
      );

      expect(apps.blocked, {'bank'});
      expect(apps.groupOff, {'game'});
      expect(apps.free, {'mail', 'chat'});
    });

    test('neither enters or leaves a list', () {
      final added = appWayChange(
        only([]),
        device,
        edit({'bank', 'game', 'chat'}, AppWay.tunnel),
      );
      final removed = appWayChange(
        except(['bank', 'game', 'chat']),
        device,
        edit({'bank', 'game', 'chat'}, AppWay.tunnel),
      );

      expect(added.added, ['chat']);
      expect(removed.after.appPackages, ['bank', 'game']);
    });

    test('a path is blocked in any case on Windows', () {
      final apps = movableApps(
        const [r'c:\bank\BANK.exe'],
        device,
        onDesktop: true,
      );

      expect(apps.blocked, {r'c:\bank\BANK.exe'});
    });

    test('an app of the same uid left on the list keeps its companion', () {
      const companions = {
        'phone': {'dialer'},
        'dialer': {'phone'},
      };
      final apps = except(['phone', 'dialer']);

      final one = appWayChange(
        apps,
        device,
        edit({'phone'}, AppWay.tunnel, companions: companions),
      );
      final both = appWayChange(
        apps,
        device,
        edit({'phone', 'dialer'}, AppWay.tunnel, companions: companions),
      );

      expect(one.held, ['phone']);
      expect(one.changes, isFalse);
      expect(both.held, isEmpty);
      expect(both.after.appPackages, isEmpty);
    });

    test('a folder left on the list keeps the programs under it', () {
      const apps = SessionApps(
        appsEnabled: true,
        appPaths: [r'C:\Tools\', r'C:\Tools\a.exe', r'C:\ToolsTwo\b.exe'],
      );

      final change = appWayChange(
        apps,
        device,
        edit(
          {r'c:\tools\A.exe', r'C:\ToolsTwo\b.exe'},
          AppWay.tunnel,
          onDesktop: true,
        ),
      );

      expect(change.held, [r'c:\tools\A.exe']);
      expect(change.after.appPaths, [r'C:\Tools\', r'C:\Tools\a.exe']);
    });

    test('two POSIX paths that differ in case are two programs', () {
      const apps = SessionApps(appsEnabled: true, appPaths: ['/opt/app/Tool']);

      final change = appWayChange(
        apps,
        device,
        edit({'/opt/app/tool'}, AppWay.past, onDesktop: true),
      );

      expect(change.after.appPaths, ['/opt/app/Tool', '/opt/app/tool']);
    });
  });

  group('the way back', () {
    test('puts the apps back in their places over later edits', () {
      final change = appWayChange(
        except(['mail', 'chat', 'music']),
        device,
        edit({'mail', 'music'}, AppWay.tunnel),
      );

      final restored = withAppWayUndone(
        except(['chat', 'news']),
        device,
        change,
        onDesktop: false,
      );

      expect(restored.appPackages, ['mail', 'chat', 'music', 'news']);
    });

    test('takes out only what it added', () {
      final change = appWayChange(
        only(['mail']),
        device,
        edit({'mail', 'chat'}, AppWay.tunnel),
      );

      final restored = withAppWayUndone(
        only(['mail', 'chat', 'news']),
        device,
        change,
        onDesktop: false,
      );

      expect(restored.appPackages, ['mail', 'news']);
    });

    test('an app blocked meanwhile does not come back', () {
      final change = appWayChange(
        except(['mail']),
        device,
        edit({'mail'}, AppWay.tunnel),
      );

      final restored = withAppWayUndone(
        except([]),
        const DevicePolicy(blockedAppPackages: ['mail']),
        change,
        onDesktop: false,
      );

      expect(restored.appPackages, isEmpty);
    });
  });
}
