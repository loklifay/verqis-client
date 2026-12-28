import 'package:verqis_client/app/navigation_tabs.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/setting_links.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the ids', () {
    test('name one setting each', () {
      final ids = SettingLink.values.map((link) => link.id).toList();

      expect(ids.toSet(), hasLength(ids.length));
    });

    test("extend the parent's id by one segment", () {
      for (final link in SettingLink.values) {
        final parent = link.parent;
        if (parent == null) {
          expect(link.id, isNot(contains('.')), reason: link.id);
          continue;
        }
        expect(link.id, startsWith('${parent.id}.'), reason: link.id);
        expect(
          link.id.substring(parent.id.length + 1),
          isNot(contains('.')),
          reason: link.id,
        );
      }
    });

    test('are found again by id', () {
      for (final link in SettingLink.values) {
        expect(SettingLink.byId(link.id), link);
      }
      expect(SettingLink.byId('dns.nowhere'), isNull);
    });
  });

  group('the location', () {
    test('of a screen is its route', () {
      expect(SettingLink.dns.location, AppRoutes.dns);
      expect(SettingLink.applicationHotkeys.location, AppRoutes.hotkeys);
    });

    test('of an item asks its screen for it', () {
      final location = Uri.parse(SettingLink.dpiBypassTlsDisorder.location);

      expect(location.path, AppRoutes.dpiManual);
      expect(
        location.queryParameters[settingParameter],
        'dpiBypass.manual.tls.disorder',
      );
    });
  });

  for (final tabs in const [
    <AppTab>[],
    [AppTab.servers, AppTab.splitTunneling, AppTab.diagnostics],
    [AppTab.share],
  ]) {
    test('every route is one the router has with ${tabs.length} more tabs', () {
      final container = ProviderContainer(
        overrides: [
          navigationTabsControllerProvider.overrideWith(() => _Tabs(tabs)),
        ],
      );
      addTearDown(container.dispose);
      final router = container.read(routerProvider);

      for (final link in SettingLink.values) {
        final match = router.configuration.findMatch(Uri.parse(link.location));
        expect(match.isError, isFalse, reason: link.id);
        expect(match.uri.path, link.route, reason: link.id);
      }
    });
  }
}

final class _Tabs extends NavigationTabsController {
  _Tabs(this.tabs);

  final List<AppTab> tabs;

  @override
  PanelPlaces build() => PanelPlaces.of(tabs);
}
