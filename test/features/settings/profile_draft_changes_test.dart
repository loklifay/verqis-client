import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/domain/settings/privacy.dart';
import 'package:verqis_client/domain/connection/ipv6_mode.dart';
import 'package:verqis_client/domain/settings/settings_profile.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/settings/ipv6_in_effect_caption.dart';
import 'package:verqis_client/features/settings/profile_draft_changes.dart';
import 'package:verqis_client/l10n/app_localizations.dart';

void main() {
  late AppLocalizations l10n;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  List<DraftChange> changes(
    ProfileSection section,
    SettingsProfile stored,
    SettingsProfile edited, {
    SessionPolicy standard = const SessionPolicy(),
    bool onDesktop = false,
  }) => draftChangesOf(
    section,
    stored: stored,
    edited: edited,
    standard: (policy: standard, network: const SessionNetwork()),
    onDesktop: onDesktop,
    appName: (app) => app.split('.').last,
    dpiBypass: false,
    l10n: l10n,
  );

  SettingsProfile profile({
    SessionRules? rules,
    SessionApps? apps,
    SessionDns? dns,
    SessionNetwork? network,
  }) => SettingsProfile(
    id: 'work',
    name: 'Work',
    rules: rules,
    apps: apps,
    dns: dns,
    network: network,
  );

  List<(String?, String?)> told(List<DraftChange> changes) => [
    for (final (:was, :now, privacy: _) in changes) (was, now),
  ];

  TrafficRule zone(String value, RuleDirection direction) =>
      TrafficRule(kind: RuleKind.zone, value: value, direction: direction);

  test('a turned rule reads both ways, new ones are named and counted', () {
    final found = changes(
      ProfileSection.rules,
      profile(
        rules: SessionRules(rules: [zone('git.example', RuleDirection.bypass)]),
      ),
      profile(
        rules: SessionRules(
          rules: [
            zone('git.example', RuleDirection.tunnel),
            for (final name in ['a', 'b', 'c', 'd', 'e'])
              zone('$name.example', RuleDirection.bypass),
          ],
        ),
      ),
    );

    final (tunnel, bypass) = (
      l10n.ruleDirectionTunnel,
      l10n.ruleDirectionBypass,
    );
    expect(told(found), [
      ('git.example · $bypass', 'git.example · $tunnel'),
      (
        null,
        'a.example · $bypass, b.example · $bypass, c.example · $bypass, '
            '${l10n.profileDraftMore(2)}',
      ),
    ]);
  });

  test('the resolvers and their transport are one line', () {
    final found = changes(
      ProfileSection.dns,
      profile(dns: const SessionDns()),
      profile(
        dns: const SessionDns(
          primaryDns: '192.0.2.53',
          dnsTransport: DnsTransport.tls,
          tunnelOnlyDns: true,
        ),
      ),
    );

    expect(told(found), [
      (
        '${l10n.mtuAutomatic} · ${l10n.dnsTransportPlain}',
        '192.0.2.53 · ${l10n.dnsTransportTls}',
      ),
      (
        '${l10n.dnsTunnelOnly}: ${l10n.commonOff}',
        '${l10n.dnsTunnelOnly}: ${l10n.commonOn}',
      ),
    ]);
  });

  test('the apps of this platform are named, the other ones only told of', () {
    final stored = profile(
      apps: const SessionApps(appPackages: ['com.example.notes']),
    );
    final edited = profile(
      apps: const SessionApps(
        appsMode: AppsMode.onlyListed,
        appPackages: ['com.example.mail'],
      ),
    );

    expect(told(changes(ProfileSection.apps, stored, edited)), [
      (l10n.appSplitAllExcept, l10n.appSplitOnlyListed),
      ('notes', 'mail'),
    ]);
    expect(
      told(changes(ProfileSection.apps, stored, edited, onDesktop: true)),
      [
        (l10n.appSplitAllExcept, l10n.appSplitOnlyListed),
        (null, l10n.profileDraftOther),
      ],
    );
  });

  test('a section made its own says so and compares with the standard one', () {
    final found = changes(
      ProfileSection.dns,
      profile(),
      profile(dns: const SessionDns(primaryDns: '192.0.2.53')),
      standard: const SessionPolicy(dns: SessionDns(primaryDns: '9.9.9.9')),
    );

    final open = l10n.dnsTransportPlain;
    expect(told(found), [
      (l10n.settingsSectionInherited, l10n.settingsSectionOwn),
      ('9.9.9.9 · $open', '192.0.2.53 · $open'),
    ]);
  });

  test('the network names IPv6 and the packet size', () {
    final found = changes(
      ProfileSection.network,
      profile(network: const SessionNetwork()),
      profile(network: const SessionNetwork(ipv6: Ipv6Mode.tunnel, mtu: 1360)),
    );

    String ipv6(Ipv6Mode mode) =>
        '${l10n.connectionIpv6Title}: ${ipv6StateLabel(l10n, mode)}';
    expect(told(found), [
      (ipv6(Ipv6Mode.block), ipv6(Ipv6Mode.tunnel)),
      (
        '${l10n.connectionMtuHeader}: ${l10n.mtuAutomatic}',
        '${l10n.connectionMtuHeader}: 1360',
      ),
    ]);
  });

  test('a setting with no line of its own is not passed over in silence', () {
    final rule = zone('git.example', RuleDirection.bypass);
    final found = changes(
      ProfileSection.rules,
      profile(rules: SessionRules(rules: [rule])),
      profile(rules: SessionRules(rules: [rule.copyWith(enabled: false)])),
    );

    expect(told(found), [(null, l10n.profileDraftOther)]);
  });

  test('an own answer is told with its name and addresses', () {
    final found = changes(
      ProfileSection.dns,
      profile(
        dns: const SessionDns(
          records: [DnsRecord(name: 'nas.example', ipv4: '192.0.2.9')],
        ),
      ),
      profile(
        dns: const SessionDns(
          records: [
            DnsRecord(name: 'nas.example', ipv4: '192.0.2.9', enabled: false),
          ],
        ),
      ),
    );

    final record = '${l10n.dnsRecordsTitle}: nas.example · 192.0.2.9';
    expect(told(found), [(record, '$record · ${l10n.commonOff}')]);
    expect(found.single.privacy, PrivacyCategory.rules);
  });
}
