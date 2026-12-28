import 'dart:async';
import 'dart:typed_data';

import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/domain/traffic/bypass_suggestion.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/features/traffic/apps_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

InstalledApp _app(
  String packageName, {
  String? name,
  bool isSystem = false,
  int? uid,
}) => InstalledApp(
  packageName: packageName,
  name: name,
  hasIcon: false,
  isLaunchable: true,
  isSystem: isSystem,
  uid: uid,
);

final List<InstalledApp> _installed = [
  _app('org.mozilla.firefox', name: 'Firefox'),
  _app('com.android.settings', name: 'Settings', isSystem: true),
  _app('com.example.bank', name: 'Bank'),
  _app('com.android.captiveportal', isSystem: true),
];

List<String> _packages(List<InstalledApp> apps) => [
  for (final app in apps) app.packageName,
];

final class _ChangingSystem extends SystemChannelDefaults {
  final StreamController<String> changes = StreamController<String>();
  List<InstalledApp> installed = _installed;
  final List<String> iconsAsked = [];
  final List<List<String>> installersAsked = [];

  @override
  Future<Map<String, String>> installersOf(List<String> packages) async {
    installersAsked.add(packages);
    return {
      for (final package in packages)
        if (package == 'com.example.shop') package: 'ru.vk.store',
    };
  }

  @override
  Future<List<InstalledApp>> installedApps() async => installed;

  @override
  Future<Uint8List?> appIcon(String packageName, {int size = 96}) async {
    iconsAsked.add(packageName);
    return Uint8List(0);
  }

  @override
  Stream<String> packageChanges() => changes.stream;
}

void main() {
  group('what the list shows', () {
    test('the firmware is left out until it is asked for', () {
      expect(_packages(viewApps(_installed, query: '', chosen: const {})), [
        'com.example.bank',
        'org.mozilla.firefox',
      ]);
      expect(
        _packages(
          viewApps(_installed, query: '', chosen: const {}, showSystem: true),
        ),
        hasLength(4),
      );
    });

    test('a chosen system application is shown anyway', () {
      expect(
        _packages(
          viewApps(
            _installed,
            query: '',
            chosen: const {'com.android.settings'},
          ),
        ),
        contains('com.android.settings'),
      );
    });

    test('a search finds a system application without the filter', () {
      // amnezia-client#3356: Gemini and the Google app are preinstalled.
      expect(
        _packages(viewApps(_installed, query: 'settings', chosen: const {})),
        ['com.android.settings'],
      );
    });

    test('a chosen application no longer installed keeps its row', () {
      final shown = viewApps(
        _installed,
        query: 'gone',
        chosen: const {'com.example.gone'},
        shown: AppsShown.chosen,
      );

      expect(_packages(shown), ['com.example.gone']);
      expect(shown.single.label, 'com.example.gone');
      expect(
        _packages(viewApps(_installed, query: '', chosen: const {})),
        isNot(contains('com.example.gone')),
      );
    });

    test('the search matches the name and the package', () {
      expect(_packages(viewApps(_installed, query: 'fire', chosen: const {})), [
        'org.mozilla.firefox',
      ]);
      expect(
        _packages(viewApps(_installed, query: 'example', chosen: const {})),
        ['com.example.bank'],
      );
    });

    test('only the chosen, or only the rest', () {
      const chosen = {'com.example.bank'};

      expect(
        _packages(
          viewApps(
            _installed,
            query: '',
            chosen: chosen,
            shown: AppsShown.chosen,
          ),
        ),
        ['com.example.bank'],
      );
      expect(
        _packages(
          viewApps(
            _installed,
            query: '',
            chosen: chosen,
            shown: AppsShown.rest,
          ),
        ),
        ['org.mozilla.firefox'],
      );
    });

    test('chosen first keeps the alphabet inside each half', () {
      expect(
        _packages(
          viewApps(
            _installed,
            query: '',
            chosen: const {'org.mozilla.firefox'},
            order: AppsOrder.chosenFirst,
          ),
        ),
        ['org.mozilla.firefox', 'com.example.bank'],
      );
    });

    test('a nameless application sorts by its package', () {
      final ordered = viewApps(
        _installed,
        query: '',
        chosen: const {},
        showSystem: true,
      );

      expect(_packages(ordered).first, 'com.example.bank');
      expect(_packages(ordered), contains('com.android.captiveportal'));
    });
  });

  group('packages sharing a uid', () {
    final shared = [
      _app('com.termux', name: 'Termux', uid: 10689),
      _app('com.termux.api', name: 'Termux:API', uid: 10689),
      _app('com.android.phone', isSystem: true, uid: 1001),
      _app('com.android.stk', isSystem: true, uid: 1001),
      _app('org.mozilla.firefox', name: 'Firefox', uid: 10580),
      _app('com.example.desktop', name: 'Program'),
    ];

    test('its members are held once, in the order of the catalogue', () {
      final groups = sharedUidGroups(shared);

      expect(_packages(groups['com.termux'] ?? const []), [
        'com.termux',
        'com.termux.api',
      ]);
      expect(groups['com.termux.api'], same(groups['com.termux']));
      expect(_packages(groups['com.android.phone'] ?? const []), [
        'com.android.phone',
        'com.android.stk',
      ]);
    });

    test('a package with a uid of its own has no entry', () {
      final groups = sharedUidGroups(shared);

      expect(groups, isNot(contains('org.mozilla.firefox')));
      expect(groups, isNot(contains('com.example.desktop')));
    });
  });

  group('packages that change', () {
    late _ChangingSystem system;
    late ProviderContainer container;

    setUp(() {
      system = _ChangingSystem();
      container = ProviderContainer(
        overrides: [systemChannelProvider.overrideWithValue(system)],
      );
      addTearDown(container.dispose);
      container.listen(installedAppsProvider, (_, _) {});
      container.listen(appIconProvider('org.mozilla.firefox'), (_, _) {});
      container.listen(appIconProvider('com.example.bank'), (_, _) {});
    });

    Future<List<String>> installedNow() async =>
        _packages(await container.read(installedAppsProvider.future));

    test('the list is asked again and only that icon', () async {
      await installedNow();
      await pumpEventQueue();
      system.iconsAsked.clear();
      system.installed = [..._installed, _app('com.example.new')];

      system.changes.add('org.mozilla.firefox');
      await pumpEventQueue();

      expect(await installedNow(), contains('com.example.new'));
      expect(system.iconsAsked, ['org.mozilla.firefox']);
    });

    test('a package installed and then removed is heard both times', () async {
      await installedNow();
      system.installed = [..._installed, _app('com.example.new')];
      system.changes.add('com.example.new');
      await pumpEventQueue();
      expect(await installedNow(), contains('com.example.new'));

      system.installed = _installed;
      system.changes.add('com.example.new');
      await pumpEventQueue();

      expect(await installedNow(), isNot(contains('com.example.new')));
    });
  });

  group('applications to send outside the tunnel', () {
    late _ChangingSystem system;
    late ProviderContainer container;

    List<Override> under(TrafficPolicy policy) => [
      systemChannelProvider.overrideWithValue(system),
      editedTrafficPolicyProvider.overrideWithValue(policy),
    ];

    Future<void> open(
      TrafficPolicy policy, {
      List<InstalledApp>? installed,
    }) async {
      system = _ChangingSystem()
        ..installed =
            installed ??
            [
              _app('ru.example.bank'),
              _app('com.example.shop'),
              _app('org.mozilla.firefox'),
            ];
      container = ProviderContainer(overrides: under(policy));
      addTearDown(container.dispose);
      container.listen(bypassCandidatesProvider, (_, _) {});
      await pumpEventQueue();
    }

    Map<String, Set<BypassSignal>>? candidates() => {
      for (final (:app, :signals, apps: _)
          in container.read(bypassCandidatesProvider).value ??
              const <BypassCandidate>[])
        app.packageName: signals,
    };

    test('each is told by its name or by its store', () async {
      await open(TrafficPolicy.empty);

      expect(candidates(), {
        'ru.example.bank': {BypassSignal.domesticPackage},
        'com.example.shop': {BypassSignal.domesticStore},
      });
    });

    test('the store is asked only of what the tunnel carries', () async {
      await open(
        TrafficPolicy(
          appsEnabled: true,
          appsMode: AppsMode.onlyListed,
          appPackages: ['com.example.shop'],
        ),
      );

      expect(system.installersAsked, [
        ['com.example.shop'],
      ]);
      expect(candidates()?.keys, ['com.example.shop']);
    });

    test('one kept inside by another package of its uid is offered with '
        'it', () async {
      await open(
        TrafficPolicy(
          appsEnabled: true,
          appsMode: AppsMode.onlyListed,
          appPackages: ['com.example.helper'],
        ),
        installed: [
          _app('ru.example.bank', uid: 10200),
          _app('com.example.helper', uid: 10200),
        ],
      );

      final offered = container.read(bypassCandidatesProvider).value;
      expect(offered?.single.app.packageName, 'ru.example.bank');
      expect(offered?.single.apps, {'ru.example.bank', 'com.example.helper'});
    });

    test('nothing in the tunnel asks of no store', () async {
      await open(
        TrafficPolicy(
          appsEnabled: true,
          appsMode: AppsMode.onlyListed,
          appPackages: ['com.example.gone'],
        ),
      );

      expect(system.installersAsked, isEmpty);
      expect(candidates(), isEmpty);
    });

    test('an «only these» list left empty keeps them all offered', () async {
      await open(
        TrafficPolicy(appsEnabled: true, appsMode: AppsMode.onlyListed),
      );

      expect(candidates()?.keys, ['ru.example.bank', 'com.example.shop']);
    });

    test('a changed policy and a new package choose them anew', () async {
      await open(TrafficPolicy.empty);

      container.updateOverrides(
        under(
          TrafficPolicy(
            appsEnabled: true,
            appsMode: AppsMode.allExceptListed,
            appPackages: ['ru.example.bank'],
          ),
        ),
      );
      await pumpEventQueue();
      expect(candidates()?.keys, ['com.example.shop']);

      system.installed = [...system.installed, _app('ru.example.new')];
      system.changes.add('ru.example.new');
      await pumpEventQueue();
      expect(candidates()?.keys, ['com.example.shop', 'ru.example.new']);
    });
  });
}
