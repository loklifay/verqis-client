import 'dart:ui';

import 'package:verqis_client/app/setting_links.dart';
import 'package:verqis_client/features/settings/setting_search.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final en = lookupAppLocalizations(const Locale('en'));
  final ru = lookupAppLocalizations(const Locale('ru'));
  final de = lookupAppLocalizations(const Locale('de'));

  List<SettingLink> search(
    String query, {
    List<AppLocalizations>? languages,
    Iterable<SettingLink> among = SettingLink.values,
  }) => searchSettings(query, among: among, languages: languages ?? [ru, en]);

  test('a setting is found by its title in the language of the interface', () {
    expect(search('размер пакета').first, SettingLink.connectionMtu);
  });

  test('English finds it whatever the interface speaks', () {
    expect(
      search('packet size', languages: [de, en]),
      contains(SettingLink.connectionMtu),
    );
    expect(search('размер пакета', languages: [de, en]), isEmpty);
  });

  test('asking again, or in another language, reads that language', () {
    expect(search('размер пакета', languages: [ru]), isNotEmpty);
    expect(search('размер пакета', languages: [ru]), isNotEmpty);
    expect(search('размер пакета', languages: [en]), isEmpty);
    expect(search('packet size', languages: [en]), isNotEmpty);
    expect(search('packet size', languages: [ru]), isEmpty);
  });

  test('the home screen shortcut is found in either language', () {
    expect(
      search('ярлык на домашний экран'),
      contains(SettingLink.applicationShortcut),
    );
    expect(
      search('shortcut on the home screen'),
      contains(SettingLink.applicationShortcut),
    );
  });

  test('the id finds it too', () {
    expect(search('mtu'), contains(SettingLink.connectionMtu));
    expect(search('dns.transport').first, SettingLink.dnsTransport);
  });

  test('every word has to be found in the same setting', () {
    const among = [SettingLink.connectionMtu, SettingLink.connectionReconnect];

    expect(search('packet reconnect', among: among), isEmpty);
    expect(search('packet size', among: among), [SettingLink.connectionMtu]);
  });

  test('the screen a setting stands on counts as one of its words', () {
    expect(
      search(
        'соединение пакет',
        languages: [ru],
        among: const [SettingLink.connectionMtu],
      ),
      [SettingLink.connectionMtu],
    );
  });

  test('a word in the title outranks the same word in a description', () {
    expect(
      search(
        'tunnel',
        among: const [
          SettingLink.connectionReconnect,
          SettingLink.splitTunnelingEnabled,
        ],
      ),
      [SettingLink.splitTunnelingEnabled, SettingLink.connectionReconnect],
    );
  });

  test('the log keeps an address for how long and how large', () {
    expect(
      search('срок ведения').first,
      SettingLink.diagnosticsLoggingLifetime,
    );
    expect(search('log limit').first, SettingLink.diagnosticsLoggingSizeLimit);
  });

  test('ё is typed as е', () {
    expect(search('еще до трех'), [SettingLink.appearanceNavigation]);
  });

  test('a query of nothing but spaces finds nothing', () {
    expect(search('   '), isEmpty);
  });

  group('a query typed on the wrong layout', () {
    SettingSearchResult anyLayout(String query) => searchSettingsAnyLayout(
      query,
      among: SettingLink.values,
      languages: [ru, en],
    );

    test('finds what the intended text finds, and says which', () {
      final result = anyLayout('hfpvth gfrtnf');

      expect(result.found.first, SettingLink.connectionMtu);
      expect(result.retyped, 'размер пакета');
    });

    test('a query that finds something is taken as typed', () {
      final result = anyLayout('mtu');

      expect(result.found, contains(SettingLink.connectionMtu));
      expect(result.retyped, isNull);
    });

    test('nothing on any layout stays nothing', () {
      final result = anyLayout('zzzzqqqq');

      expect(result.found, isEmpty);
      expect(result.retyped, isNull);
    });
  });
}
