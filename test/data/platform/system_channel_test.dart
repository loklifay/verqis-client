import 'dart:convert';
import 'dart:io';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/platform/linux_applications.dart';
import 'package:verqis_client/data/platform/pigeon/system.g.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const MethodChannel _methods = MethodChannel('io.verqis.client/system');

/// The Android side of the channel: answers what a test set and records what
/// crossed.
final class _SystemHost extends SystemHostApi {
  List<InstalledAppMessage> apps = [];
  AppLanguageMessage? language;
  List<ProcessExitMessage> exits = [];
  ObservedNetworkMessage? network;
  NetworkNamesAnswerMessage names = NetworkNamesAnswerMessage.refused;
  LocalNetworkAnswerMessage localNetwork = LocalNetworkAnswerMessage.refused;
  Object? failure;

  final List<String?> languagesSet = [];
  final List<NightModeMessage> nightModesSet = [];
  final List<(String, int)> iconsAsked = [];
  final List<int> exitsAskedSince = [];
  final List<String> detailsOpened = [];
  final List<List<String>> installersAsked = [];

  @override
  Future<List<InstalledAppMessage>> installedApps() async => apps;

  @override
  Future<Map<String, String>> installersOf(List<String> packages) async {
    installersAsked.add(packages);
    return {'org.mozilla.firefox': 'com.android.vending'};
  }

  @override
  Future<AppLanguageMessage?> appLanguage() async => language;

  @override
  Future<ObservedNetworkMessage?> currentNetwork() async => network;

  @override
  Future<NetworkNamesAnswerMessage> requestNetworkNames() async => names;

  @override
  Future<LocalNetworkAnswerMessage> requestLocalNetwork() async => localNetwork;

  @override
  Future<void> setAppLanguage(String? languageCode) async =>
      languagesSet.add(languageCode);

  @override
  Future<bool> setNightMode(NightModeMessage mode) async {
    nightModesSet.add(mode);
    return true;
  }

  @override
  Future<Uint8List> appIcon(String packageName, int size) async {
    final thrown = failure;
    if (thrown != null) throw thrown;
    iconsAsked.add((packageName, size));
    return Uint8List.fromList(<int>[1, 2, 3]);
  }

  @override
  Future<bool> openAppDetails(String packageName) async {
    detailsOpened.add(packageName);
    return true;
  }

  @override
  Future<List<ProcessExitMessage>> processExits(int sinceMillis) async {
    exitsAskedSince.add(sinceMillis);
    return exits;
  }
}

InstalledAppMessage _app(
  String packageName, {
  String? name,
  bool launchable = true,
  int? uid,
  int? firstInstalled,
}) => InstalledAppMessage(
  packageName: packageName,
  name: name,
  hasIcon: name != null,
  launchable: launchable,
  system: false,
  uid: uid,
  firstInstalled: firstInstalled,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late _SystemHost host;
  late AndroidSystemChannel channel;

  setUp(() {
    host = _SystemHost();
    channel = AndroidSystemChannel(api: host);
  });

  group('installed apps', () {
    setUp(
      () => host.apps = [
        _app(
          'org.mozilla.firefox',
          name: 'Firefox',
          uid: 10123,
          firstInstalled: 1700000000000,
        ),
        _app('com.example.headless', launchable: false),
      ],
    );

    test('an app without a label falls back to its package name', () async {
      final apps = await channel.installedApps();

      expect(apps.first.label, 'Firefox');
      expect(apps.last.name, isNull);
      expect(apps.last.label, 'com.example.headless');
      expect(apps.last.isLaunchable, isFalse);
    });

    test('the store that installed an app crosses the boundary', () async {
      final installers = await channel.installersOf([
        'org.mozilla.firefox',
        'com.example.headless',
      ]);

      expect(installers, {'org.mozilla.firefox': 'com.android.vending'});
      expect(host.installersAsked, [
        ['org.mozilla.firefox', 'com.example.headless'],
      ]);
    });

    test('the uid crosses the boundary where the platform has one', () async {
      final apps = await channel.installedApps();

      expect(apps.first.uid, 10123);
      expect(apps.last.uid, isNull);
    });

    test('the first install crosses the boundary as a UTC moment', () async {
      final apps = await channel.installedApps();

      expect(
        apps.first.firstInstalled,
        DateTime.fromMillisecondsSinceEpoch(1700000000000, isUtc: true),
      );
      expect(apps.last.firstInstalled, isNull);
    });

    test('a build without the plugin reports a missing channel', () {
      expect(
        AndroidSystemChannel().installedApps(),
        throwsA(const PlatformFailure(PlatformFailureReason.channelMissing)),
      );
    });
  });

  group('Windows', () {
    tearDown(() => messenger.setMockMethodCallHandler(_methods, null));

    void answer(Object? reply) =>
        messenger.setMockMethodCallHandler(_methods, (_) async => reply);

    final windows = WindowsSystemChannel(
      ownExecutable: r'C:\Program Files\Verqis\verqis.exe',
    );

    test('this program is left out of the list', () async {
      answer(
        jsonEncode(<Object?>[
          <String, Object?>{'package': r'C:\Program Files\Bank\bank.exe'},
          <String, Object?>{'package': r'c:\program files\verqis\VERQIS.exe'},
        ]),
      );

      final apps = await windows.installedApps();

      expect(apps.map((app) => app.packageName), [
        r'C:\Program Files\Bank\bank.exe',
      ]);
    });

    test('an entry without a package name is skipped', () async {
      answer(jsonEncode(<Object?>[<String, Object?>{}, 'nonsense']));

      expect(await windows.installedApps(), isEmpty);
    });

    test('anything but a list is a failed call', () async {
      answer('{}');

      expect(
        windows.installedApps(),
        throwsA(const PlatformFailure(PlatformFailureReason.callFailed)),
      );
    });
  });

  group('the network under the tunnel', () {
    test('its fingerprint, name and cost cross the boundary', () async {
      host.network = ObservedNetworkMessage(
        transport: 'wifi',
        subnet: '192.168.1.0/24',
        gateway: '192.168.1.1',
        name: 'Home',
        metered: true,
      );

      final network = await channel.currentNetwork();

      expect(
        network?.fingerprint,
        const NetworkFingerprint(
          transport: NetworkTransport.wifi,
          subnet: '192.168.1.0/24',
          gateway: '192.168.1.1',
        ),
      );
      expect(network?.name, 'Home');
      expect(network?.metered, isTrue);
    });

    test('a transport this build does not know is no network', () async {
      host.network = ObservedNetworkMessage(
        transport: 'satellite',
        subnet: null,
        gateway: null,
        name: null,
        metered: false,
      );

      expect(await channel.currentNetwork(), isNull);
    });

    test('a blocked permission names the switch to turn on', () async {
      host.names = NetworkNamesAnswerMessage.nearbyDevicesBlocked;

      expect(
        await channel.requestNetworkNames(),
        NetworkNamesAnswer.nearbyDevicesBlocked,
      );
    });

    test('a local network the system stopped asking about says so', () async {
      host.localNetwork = LocalNetworkAnswerMessage.blocked;

      expect(await channel.requestLocalNetwork(), LocalNetworkAnswer.blocked);
    });
  });

  group('the language of the application', () {
    test('a system that keeps none answers with null', () async {
      expect(await channel.appLanguage(), isNull);
    });

    test('the device language kept by the system is a null code', () async {
      host.language = AppLanguageMessage(languageCode: null);

      expect(await channel.appLanguage(), (languageCode: null));
    });

    test('the code handed down crosses the boundary', () async {
      await channel.setAppLanguage('id');
      await channel.setAppLanguage(null);

      expect(host.languagesSet, ['id', null]);
    });
  });

  group('the night mode of the application', () {
    test('each brightness crosses the boundary, none as the system', () async {
      await channel.setNightMode(Brightness.dark);
      await channel.setNightMode(Brightness.light);
      await channel.setNightMode(null);

      expect(host.nightModesSet, [
        NightModeMessage.dark,
        NightModeMessage.light,
        NightModeMessage.followSystem,
      ]);
    });
  });

  group('icons', () {
    test('the requested size crosses the boundary', () async {
      final icon = await channel.appIcon('org.mozilla.firefox', size: 64);

      expect(icon, <int>[1, 2, 3]);
      expect(host.iconsAsked, [('org.mozilla.firefox', 64)]);
    });

    test('a platform error becomes a domain failure', () async {
      host.failure = PlatformException(code: 'system_unavailable');

      expect(
        channel.appIcon('org.mozilla.firefox'),
        throwsA(const PlatformFailure(PlatformFailureReason.callFailed)),
      );
    });
  });

  group('how the processes ended', () {
    const int timestamp = 1757667600000;

    ProcessExitMessage exit(int reason) => ProcessExitMessage(
      process: 'io.verqis.client:verqisAwgService',
      reason: reason,
      timestampMillis: timestamp,
    );

    test('the moment asked about crosses the boundary', () async {
      final since = DateTime.utc(2026, 9, 12, 9);

      await channel.processExits(since: since);

      expect(host.exitsAskedSince, [since.millisecondsSinceEpoch]);
    });

    test('only a fault of the process reads as a crash', () async {
      host.exits = [
        for (final reason in <int>[4, 5, 6, 7, 1, 2, 3, 10, 16]) exit(reason),
      ];

      final exits = await channel.processExits(since: DateTime.utc(2026));

      expect(
        <bool>[for (final exit in exits) exit.crashed],
        <bool>[true, true, true, true, false, false, false, false, false],
      );
      expect(exits.first.process, 'io.verqis.client:verqisAwgService');
      expect(exits.first.at, DateTime.fromMillisecondsSinceEpoch(timestamp));
    });

    test('a platform that keeps no record answers with none', () async {
      expect(
        await const UnsupportedSystemChannel().processExits(
          since: DateTime.utc(2026),
        ),
        isEmpty,
      );
    });
  });

  group('showing an app where it lives', () {
    final started = <(String, List<String>)>[];
    Future<void> record(String executable, List<String> arguments) async =>
        started.add((executable, arguments));

    setUp(started.clear);

    test('a package opens its page in the system settings', () async {
      expect(await channel.showApp('org.mozilla.firefox'), isTrue);

      expect(host.detailsOpened, ['org.mozilla.firefox']);
    });

    test('a Windows program is selected in Explorer', () async {
      final windows = WindowsSystemChannel(launch: record);

      expect(await windows.showApp(r'C:\Program Files\Bank\bank.exe'), isTrue);

      expect(started.single.$1, 'explorer.exe');
      expect(started.single.$2, [
        '/select,',
        r'C:\Program Files\Bank\bank.exe',
      ]);
    });

    test('a Linux program opens its folder, not itself', () async {
      final linux = LinuxSystemChannel(
        directories: XdgDirectories.of(const {}),
        launch: record,
      );

      expect(await linux.showApp('/opt/bank/bin/bank'), isTrue);

      expect(started.single.$2, ['/opt/bank/bin']);
    });

    test('a file manager that does not start is a no', () async {
      final windows = WindowsSystemChannel(
        launch: (_, _) async =>
            throw const ProcessException('explorer.exe', <String>[]),
      );

      expect(await windows.showApp(r'C:\bank.exe'), isFalse);
    });
  });
}
