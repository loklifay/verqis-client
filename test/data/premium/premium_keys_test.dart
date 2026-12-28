import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/config_import.dart';
import 'package:verqis_client/data/premium/premium_gateway.dart';
import 'package:verqis_client/data/premium/premium_keys.dart';
import 'package:verqis_client/domain/icons/chosen_icon.dart';
import 'package:verqis_client/domain/server/premium_account.dart';
import 'package:verqis_client/domain/server/server.dart';

import '../config/config_fixtures.dart';
import '../storage/in_memory_secure_store.dart';

void main() {
  late InMemorySecureStore store;
  late PremiumKeys keys;

  setUp(() {
    store = InMemorySecureStore(entries: {'Premium/group': 'key'});
    keys = PremiumKeys(store);
  });

  Server server() => switch (importConfigFromText(awgConf)) {
    Success(:final value) => value.server,
    Failure(:final failure) => fail('not imported: $failure'),
  };

  UnwrittenIssue issue() => UnwrittenIssue(
    country: 'de-fra',
    protocol: PremiumProtocol.awg,
    issued: PremiumIssued(
      server: server(),
      accessExpiresAt: DateTime.utc(2099),
    ),
    issuedAt: DateTime.utc(2026, 11, 14, 12),
  );

  Future<Map<String, UnwrittenIssue>> unwritten() async =>
      switch (await keys.unwritten()) {
        Success(:final value) => value,
        Failure(:final failure) => fail('unreadable: $failure'),
      };

  Future<String?> keyOf(String groupId) async =>
      switch (await keys.read(groupId)) {
        Success(:final value) => value,
        Failure(:final failure) => fail('unreadable: $failure'),
      };

  Future<Map<String, Object?>> stored() async => switch (await store.load()) {
    Success(:final value) => value,
    Failure(:final failure) => fail('unreadable: $failure'),
  };

  group('PremiumKeys', () {
    test('an unwritten issue comes back whole beside the key', () async {
      final kept = issue();

      await keys.keepUnwritten('group', kept);

      final read = (await unwritten())['group'];
      expect(read?.country, 'de-fra');
      expect(read?.protocol, PremiumProtocol.awg);
      expect(read?.issuedAt, kept.issuedAt);
      expect(read?.issued.accessExpiresAt, DateTime.utc(2099));
      expect(read?.issued.server.hostName, kept.issued.server.hostName);
      expect(
        read?.issued.server.containers.single.containerName,
        kept.issued.server.containers.single.containerName,
      );
      expect(await keyOf('group'), 'key');
    });

    test('a record this version cannot read is left out', () async {
      store = InMemorySecureStore(
        entries: {
          'Premium/group': 'key',
          'PremiumUnwritten/group': {'country': 'nl'},
        },
      );
      keys = PremiumKeys(store);

      expect(await unwritten(), isEmpty);
      expect(await keyOf('group'), 'key');
    });

    test('another key drops the issue and keeps what others wrote', () async {
      await keys.keepUnwritten('group', issue());
      await keys.keepUnwritten('other', issue());
      await store.update((entries) => {...entries, 'Elsewhere/field': 1});

      await keys.write('group', 'another');

      expect((await unwritten()).keys, ['other']);
      expect(await stored(), containsPair('Elsewhere/field', 1));
      expect(await keyOf('group'), 'another');
    });

    test(
      'forgetting a group drops its key, its issue and its labels',
      () async {
        await keys.keepUnwritten('group', issue());
        await keys.writeLabel('group', 'nl', const PremiumFileLabel(name: 'A'));
        await keys.writeLabel('other', 'nl', const PremiumFileLabel(name: 'B'));

        await keys.forget('group');

        expect((await stored()).keys, ['PremiumFile/other/nl']);
      },
    );

    test('a file label comes back by country, icon and all', () async {
      const label = PremiumFileLabel(
        name: 'Masha',
        icon: SymbolIcon(IconSymbol.mobile),
      );
      await keys.writeLabel('group', 'de-fra', label);
      await keys.writeLabel('group', 'nl', const PremiumFileLabel(name: 'X'));
      await keys.writeLabel('group', 'nl', null);

      expect(
        switch (await keys.labels('group')) {
          Success(:final value) => value,
          Failure(:final failure) => fail('unreadable: $failure'),
        },
        {'de-fra': label},
      );
      expect(await keyOf('group'), 'key');
    });
  });
}
