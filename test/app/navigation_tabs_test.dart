import 'package:verqis_client/app/navigation_tabs.dart';
import 'package:verqis_client/app/routes.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('the places on the panel', () {
    test('are home first and settings last, the chosen ones between', () {
      expect(PanelPlaces([AppTab.diagnostics, null, AppTab.servers]).tabs, [
        AppTab.home,
        AppTab.diagnostics,
        AppTab.servers,
        AppTab.settings,
      ]);
      expect(PanelPlaces.of(const []).tabs, [AppTab.home, AppTab.settings]);
    });

    test('keep an empty place where it stands through the setting', () {
      final places = PanelPlaces([null, AppTab.share, null]);

      expect(places.encode(), ['', 'share', '']);
      expect(PanelPlaces.decode(places.encode()), places);
    });

    test('leave a place empty for a name that cannot stand there', () {
      expect(
        PanelPlaces.decode(const ['home', 'servers', 'servers', 'gone']).places,
        [null, AppTab.servers, null],
      );
      expect(PanelPlaces.decode(const ['share']).places, [
        AppTab.share,
        null,
        null,
      ]);
    });

    test('offer the tabs that stand nowhere', () {
      expect(PanelPlaces([AppTab.share, null, AppTab.servers]).free, [
        AppTab.splitTunneling,
        AppTab.diagnostics,
      ]);
    });

    test('take a tab from where it stood when it is put elsewhere', () {
      final places = PanelPlaces([AppTab.share, AppTab.servers, null]);

      expect(places.put(2, AppTab.share).places, [
        null,
        AppTab.servers,
        AppTab.share,
      ]);
      expect(places.put(0, null).places, [null, AppTab.servers, null]);
    });

    test('shift the others, empty ones too, when a tab is moved', () {
      final places = PanelPlaces([AppTab.share, null, AppTab.servers]);

      expect(places.move(0, 2).places, [null, AppTab.servers, AppTab.share]);
      expect(places.move(2, 0).places, [AppTab.servers, AppTab.share, null]);
      expect(places.move(1, 1), places);
    });

    test('reorder the standing tabs around the empty places', () {
      final places = PanelPlaces([AppTab.share, null, AppTab.servers]);

      expect(places.reorder(0, 1).places, [AppTab.servers, null, AppTab.share]);
      expect(places.reorder(1, 0), places.reorder(0, 1));
      expect(places.reorder(0, 0), places);
    });
  });

  group('the tab a screen belongs to', () {
    final all = [
      AppTab.home,
      AppTab.servers,
      AppTab.share,
      AppTab.splitTunneling,
      AppTab.diagnostics,
      AppTab.settings,
    ];
    final none = PanelPlaces.of(const []).tabs;

    test('is the one whose root the path starts with, the longest winning', () {
      expect(tabOf(AppRoutes.home, all), AppTab.home);
      expect(tabOf(AppRoutes.serverDetails, all), AppTab.servers);
      expect(tabOf(AppRoutes.protocolXray, all), AppTab.servers);
      expect(tabOf(AppRoutes.shareKeyRules, all), AppTab.share);
      expect(tabOf(AppRoutes.siteSplitTunneling, all), AppTab.splitTunneling);
      expect(tabOf(AppRoutes.routeCheck, all), AppTab.diagnostics);
      expect(tabOf(AppRoutes.logging, all), AppTab.diagnostics);
      expect(tabOf(AppRoutes.dns, all), AppTab.settings);
    });

    test('is the host while its own tab is off the panel', () {
      expect(tabOf(AppRoutes.serverDetails, none), AppTab.home);
      expect(tabOf(AppRoutes.share, none), AppTab.settings);
      expect(tabOf(AppRoutes.geoCountries, none), AppTab.settings);
      expect(tabOf(AppRoutes.networkCheck, none), AppTab.settings);
    });

    test('is none for the flows that open over every tab', () {
      for (final flow in const [
        AppRoutes.setupSource,
        AppRoutes.setupInstalling,
        AppRoutes.intro,
        AppRoutes.importQr,
        AppRoutes.importPreview,
        AppRoutes.premiumConnect,
      ]) {
        expect(tabOf(flow, all), isNull, reason: flow);
      }
    });

    test('does not take a path that only shares a prefix with a root', () {
      expect(tabOf('/serversx', all), isNull);
      expect(tabOf('/settings-old', all), isNull);
    });
  });
}
