import 'package:verqis_client/app/setting_links.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/tunnel/tunnel_channel_provider.dart';
import 'package:verqis_client/features/networks/trusted_networks_providers.dart';
import 'package:verqis_client/features/settings/setting_registry.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../data/platform/television_system_channel.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

void main() {
  ProviderContainer containerWith({
    bool trustedNetworks = true,
    bool desktop = true,
    bool boundsLogSize = false,
  }) {
    final container = ProviderContainer(
      overrides: [
        trustedNetworksSupportedProvider.overrideWithValue(trustedNetworks),
        onDesktopHostProvider.overrideWithValue(desktop),
        tunnelChannelProvider.overrideWithValue(
          FakeTunnelChannel()..boundsLogSize = boundsLogSize,
        ),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  group('what is offered', () {
    test('a row is not offered where its screen is not', () {
      final absent = containerWith(trustedNetworks: false);
      final present = containerWith();

      expect(
        settingOffered(SettingLink.trustedNetworksCurrent, absent.read),
        isFalse,
      );
      expect(
        settingOffered(SettingLink.trustedNetworksCurrent, present.read),
        isTrue,
      );
    });

    test('a row the platform does not draw is not offered', () {
      final phone = containerWith(desktop: false);

      expect(settingOffered(SettingLink.dnsLocalResolver, phone.read), isFalse);
      expect(settingOffered(SettingLink.dnsResolvers, phone.read), isTrue);
    });

    test('waiting for a network is offered wherever its switch is drawn', () {
      for (final supported in [true, false]) {
        final container = ProviderContainer(
          overrides: [
            onDesktopHostProvider.overrideWithValue(false),
            waitForNetworkSupportedProvider.overrideWithValue(supported),
          ],
        );
        addTearDown(container.dispose);

        expect(
          settingOffered(SettingLink.connectionWaitForNetwork, container.read),
          supported,
        );
      }
    });

    test('the log size limit is offered only where it bounds a file', () {
      final service = containerWith();
      final tunnel = containerWith(desktop: false, boundsLogSize: true);

      expect(
        settingOffered(SettingLink.diagnosticsLoggingSizeLimit, service.read),
        isFalse,
      );
      expect(
        settingOffered(SettingLink.diagnosticsLoggingSizeLimit, tunnel.read),
        isTrue,
      );
      expect(
        settingOffered(SettingLink.diagnosticsLoggingLifetime, service.read),
        isTrue,
      );
    });

    test('a row hidden behind a switch names it, one of another platform names '
        'none', () {
      final phone = ProviderContainer(
        overrides: [
          onDesktopHostProvider.overrideWithValue(false),
          dpiBypassEnabledControllerProvider.overrideWithBuild((_, _) => false),
          connectionFallbackEnabledControllerProvider.overrideWithBuild(
            (_, _) => false,
          ),
        ],
      );
      addTearDown(phone.dispose);

      expect(
        settingWaitingFor(SettingLink.connectionFreezeProbe, phone.read),
        SettingLink.connectionFallback,
      );
      expect(
        settingWaitingFor(SettingLink.dpiBypassServices, phone.read),
        SettingLink.dpiBypassEnabled,
      );
      for (final link in [
        SettingLink.dpiBypassEnabled,
        SettingLink.dnsLocalResolver,
        SettingLink.dnsResolvers,
      ]) {
        expect(settingWaitingFor(link, phone.read), isNull, reason: link.id);
      }
    });

    test('a file is saved but not restored where nothing picks one', () async {
      final television = ProviderContainer(
        overrides: [
          systemChannelProvider.overrideWithValue(
            const TelevisionSystemChannel(),
          ),
        ],
      );
      addTearDown(television.dispose);
      await television.read(deviceTraitsControllerProvider.notifier).load();

      expect(settingOffered(SettingLink.backupExport, television.read), isTrue);
      expect(
        settingOffered(SettingLink.backupRestore, television.read),
        isFalse,
      );
      expect(
        settingOffered(SettingLink.backupRestore, containerWith().read),
        isTrue,
      );
    });
  });

  test('the way to a setting starts at the screen listed in Settings', () {
    expect(SettingLink.dpiBypassTlsDisorder.ancestors, [
      SettingLink.dpiBypass,
      SettingLink.dpiBypassManual,
      SettingLink.dpiBypassTls,
    ]);
    expect(SettingLink.dpiBypassTlsDisorder.top, SettingLink.dpiBypass);
    expect(SettingLink.dpiBypass.ancestors, isEmpty);
  });

  test('every screen listed in Settings has a glyph of its own', () {
    for (final link in SettingLink.values) {
      if (link.parent != null) continue;
      expect(link.icon, isNot(AppIcons.settings), reason: link.id);
    }
  });

  test('every screen listed in Settings stands in one group', () {
    final grouped = [for (final group in SettingGroup.values) ...group.links];
    expect(
      grouped,
      unorderedEquals([
        for (final link in SettingLink.values)
          if (link.parent == null) link,
      ]),
    );
  });
}
