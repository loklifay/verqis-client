import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/server_catalog_codec.dart';
import 'package:verqis_client/domain/server/server_catalog.dart';
import 'package:verqis_client/domain/server/premium_account.dart';
import 'package:verqis_client/domain/icons/chosen_icon.dart';
import 'package:verqis_client/domain/server/subscription.dart';
import 'package:verqis_client/domain/server/subscription_view.dart';

/// Through JSON text, as the store writes it.
ServerCatalog _roundTrip(ServerCatalog catalog) => decodeServerCatalog(
  jsonDecode(jsonEncode({'catalog': encodeServerCatalog(catalog)}))
      as Map<String, Object?>,
  'catalog',
);

void main() {
  test('groups, their servers and the top level survive the store', () {
    const catalog = ServerCatalog([
      ServerEntry('a'),
      GroupEntry(
        ServerGroup(
          id: 'g',
          name: 'Work',
          icon: FlagIcon('de'),
          hidden: true,
          serverIds: ['b', 'c'],
        ),
      ),
    ]);

    expect(_roundTrip(catalog), catalog);
  });

  test('a subscription keeps everything the provider said', () {
    final catalog = ServerCatalog([
      GroupEntry(
        ServerGroup(
          id: 's',
          name: 'Provider',
          serverIds: const ['n1'],
          source: SubscriptionSource(
            url: 'https://panel.example/sub/token',
            interval: SubscriptionInterval.hours6,
            followsTitle: false,
            sendsDeviceId: true,
            userAgent: 'Happ/3.0.0',
            launchChoice: false,
            serverResolvers: const ['tls://9.9.9.9:853'],
            failure: SubscriptionFailure(
              SubscriptionFailureReason.provider,
              said: 'Quota exceeded',
              askAfter: DateTime.utc(2026, 10, 9, 9),
            ),
            failingSince: DateTime.utc(2026, 10, 9, 8),
            arrival: SubscriptionArrival(
              title: 'Provider',
              providerHours: 24,
              usage: SubscriptionUsage(
                upload: 1,
                download: 2,
                total: 3,
                expire: DateTime.utc(2026, 11, 1),
                refill: DateTime.utc(2026, 10, 15),
              ),
              supportUrl: 'https://t.me/support',
              webPageUrl: 'https://provider.example',
              announce: 'Hello',
              announceUrl: 'https://t.me/provider/1',
              refreshesOnLaunch: true,
              updatedAt: DateTime.utc(2026, 10, 10, 12),
              changes: const SubscriptionChanges(
                added: 1,
                removed: 2,
                kept: 'n1',
              ),
              nodes: const {
                'n1': SubscriptionNode(identity: 'abc', name: 'Node'),
              },
              skipped: const [
                SkippedNode(
                  name: 'Tokyo',
                  failure: ConfigFailure(
                    ConfigFailureReason.unsupportedProtocol,
                    detail: 'tuic',
                  ),
                ),
                SkippedNode.saved(name: 'Proxy', savedReason: 'socks'),
              ],
              entityTag: (
                url: 'https://backup.example/sub/token',
                value: 'W/"v7"',
              ),
            ),
            view: const SubscriptionView(
              sort: SubscriptionSort.ping,
              hideSilent: true,
              pingFrom: 20,
              pingTo: 150,
              protocols: {'VLESS · REALITY'},
              countries: {'nl'},
              nameEmoji: NameEmoji.all,
            ),
          ),
        ),
      ),
    ]);

    final read = _roundTrip(catalog).groups.single.subscription!;
    final written = catalog.groups.single.subscription!;

    expect(read.url, written.url);
    expect(read.interval, SubscriptionInterval.hours6);
    expect(read.followsTitle, isFalse);
    expect(read.sendsDeviceId, isTrue);
    expect(read.userAgent, 'Happ/3.0.0');
    expect(read.launchChoice, isFalse, reason: 'an off chosen here is kept');
    expect(read.refreshesOnLaunch, isFalse);
    expect(read.serverResolvers, ['tls://9.9.9.9:853']);
    expect(read.arrival.usage?.expire?.toUtc(), DateTime.utc(2026, 11, 1));
    expect(read.arrival.updatedAt?.toUtc(), DateTime.utc(2026, 10, 10, 12));
    expect(read.failure?.reason, SubscriptionFailureReason.provider);
    expect(read.failure?.said, 'Quota exceeded');
    expect(read.failure?.askAfter?.toUtc(), DateTime.utc(2026, 10, 9, 9));
    expect(read.failingSince?.toUtc(), DateTime.utc(2026, 10, 9, 8));
    expect(read.arrival.title, 'Provider');
    expect(read.arrival.providerHours, 24);
    expect(read.arrival.nodes, written.arrival.nodes);
    expect(read.arrival.skipped, written.arrival.skipped);
    expect(read.arrival.announce, 'Hello');
    expect(read.arrival.announceUrl, 'https://t.me/provider/1');
    expect(read.arrival.refreshesOnLaunch, isTrue);
    expect(read.arrival.changes, written.arrival.changes);
    expect(read.view, written.view);
  });

  test('a subscription shown as it came stores no view', () {
    const source = SubscriptionSource(url: 'https://panel.example/sub/token');
    final catalog = ServerCatalog([
      GroupEntry(ServerGroup(id: 's', name: 'Provider', source: source)),
    ]);

    expect(jsonEncode(encodeServerCatalog(catalog)), isNot(contains('"view"')));
    expect(_roundTrip(catalog).groups.single.subscription?.view, source.view);
  });

  test('a group keeps its pinned servers, and stores none when none are', () {
    const catalog = ServerCatalog([
      GroupEntry(
        ServerGroup(id: 'g', name: 'G', serverIds: ['a', 'b'], pinned: {'b'}),
      ),
    ]);

    expect(_roundTrip(catalog).groups.single.pinned, {'b'});
    expect(
      jsonEncode(
        encodeServerCatalog(
          const ServerCatalog([
            GroupEntry(ServerGroup(id: 'g', name: 'G', serverIds: ['a'])),
          ]),
        ),
      ),
      isNot(contains('"pinned"')),
    );
  });

  test('a Premium group keeps its account and its device', () {
    final source = PremiumSource(
      account: PremiumAccount(
        plan: 'Premium',
        endsAt: DateTime(2027, 4, 19, 8, 31),
        activeDevices: 3,
        maxDevices: 7,
        countries: const [
          PremiumCountry(
            code: 'de-fra',
            name: 'Frankfurt',
            flag: 'de',
            protocols: ['awg', 'vless'],
          ),
        ],
        issued: [
          PremiumIssue(
            code: 'fi',
            name: 'Finland',
            downloadedAt: DateTime(2026, 9, 1, 10),
            updatedAt: DateTime(2026, 9, 2, 10),
            kind: 'gateway_account',
            installation: '6e1d4c2b-0000-4000-8000-000000000001',
            os: 'android',
          ),
        ],
        renewable: true,
        support: const PremiumSupport(
          telegram: '@support',
          website: 'https://example.org',
          websiteName: 'Example',
        ),
      ),
      interval: SubscriptionInterval.hours24,
      refreshesOnLaunch: false,
      country: 'de-fra',
      protocol: PremiumProtocol.vless,
      accessExpiresAt: DateTime(2026, 10, 13, 20),
      issuedAt: DateTime(2026, 10, 13, 18),
      updatedAt: DateTime(2026, 10, 13, 12),
      failure: PremiumFailureReason.inactive,
    );
    final catalog = ServerCatalog([
      GroupEntry(
        ServerGroup(
          id: 'p',
          name: 'Amnezia Premium',
          serverIds: const ['server-1'],
          source: source,
        ),
      ),
    ]);

    final read = _roundTrip(catalog).groups.single;

    expect(read.source, source);
    expect(switch (read.source) {
      PremiumSource(:final updatedAt?) => updatedAt.isUtc,
      _ => null,
    }, isFalse);
    expect(read.subscription, isNull);
    expect(read.isManaged, isTrue);
  });

  test('a row this build cannot read is dropped', () {
    expect(
      decodeServerCatalog({
        'catalog': [
          {'server': 'a'},
          {'unknown': 1},
          {
            'group': {'name': 'no id'},
          },
        ],
      }, 'catalog'),
      const ServerCatalog([ServerEntry('a')]),
    );
  });
}
