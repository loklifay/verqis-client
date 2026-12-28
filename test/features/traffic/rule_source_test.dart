import 'dart:async';
import 'dart:io';

import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/poll.dart';
import 'package:verqis_client/data/geo/provider_geo_store.dart';
import 'package:verqis_client/data/storage/storage_providers.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/traffic/rule_list_format.dart';
import 'package:verqis_client/data/traffic/rule_list_store.dart';
import 'package:verqis_client/data/traffic/rule_source_fetcher.dart';
import 'package:verqis_client/data/traffic/traffic_policy_codec.dart';
import 'package:verqis_client/domain/settings/settings_profile.dart';
import 'package:verqis_client/domain/traffic/rule_draft.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/servers/provider_geo_tables_providers.dart';
import 'package:verqis_client/features/settings/settings_profiles_providers.dart';
import 'package:verqis_client/features/traffic/list_upkeep.dart';
import 'package:verqis_client/features/traffic/rule_labels.dart';
import 'package:verqis_client/features/traffic/rule_list_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../data/storage/in_memory_secure_store.dart';

/// [answers] is queued by address, so a source can fail once and then work.
final class _FakeSource {
  final List<Uri> asked = [];
  final List<FetchedList> answers = [];

  /// Holds the next fetch until completed, as a slow host would.
  Completer<FetchedList>? held;

  /// Holds only the next fetch, the ones after it are answered.
  Completer<FetchedList>? heldOnce;

  Future<FetchedList> fetch(Uri url) async {
    asked.add(url);
    if (held case final waiting?) return waiting.future;
    if (heldOnce case final waiting?) {
      heldOnce = null;
      return waiting.future;
    }
    return answers.isEmpty
        ? (body: null, failure: RuleSourceFailure.unreachable)
        : answers.removeAt(0);
  }
}

/// Polled, since a loaded machine delays the tick.
Future<bool> _ticked(_FakeSource source) => pollUntil(
  const Duration(seconds: 5),
  const Duration(milliseconds: 5),
  () => source.asked.length > 2,
);

/// The upkeep also asks whether the shared Telegram list is on.
late SharedPreferencesWithCache _preferences;

/// Where the list files and their tables of the last container are kept.
late Directory _files;

ProviderContainer _container(
  _FakeSource source, {
  bool tunnelUp = true,
  Duration? tick,
  InMemorySecureStore? profiles,
  InMemorySecureStore? policy,
  InMemorySecureStore? checks,
  bool filesKept = true,
}) {
  final files = _files = Directory.systemTemp.createTempSync('rule-lists');
  addTearDown(() => files.deleteSync(recursive: true));
  Future<Directory?> root() async => filesKept ? files : null;
  final container = ProviderContainer(
    overrides: [
      listChecksStoreProvider.overrideWith(
        (ref) async => checks ?? InMemorySecureStore(),
      ),
      trafficPolicyStoreProvider.overrideWith(
        (ref) async => policy ?? InMemorySecureStore(),
      ),
      ruleListStoreProvider.overrideWithValue(RuleListStore(root)),
      providerGeoTablesStoreProvider.overrideWithValue(
        ProviderGeoTablesStore(root),
      ),
      settingsProfilesStoreProvider.overrideWith(
        (ref) async => profiles ?? InMemorySecureStore(),
      ),
      ruleSourceFetchProvider.overrideWithValue(source.fetch),
      tunnelIsUpProvider.overrideWithValue(tunnelUp),
      ruleSourceTickProvider.overrideWithValue(tick),
      sharedPreferencesProvider.overrideWithValue(_preferences),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

const String _list = '''
# what a public list looks like
example.ru
*.zone.example
203.0.113.0/24
''';

/// What [_list] keeps in a file: a plain line is a zone.
final RuleListWrite _listed = writeRuleList(
  names: const [],
  zones: ['example.ru', 'zone.example'],
);

String _digestOfZone(String zone) =>
    writeRuleList(names: const [], zones: [zone]).description.digest;

void main() {
  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    _preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
  });

  group('a category filled from a list', () {
    test('the list arrives and becomes its rules', () async {
      final source = _FakeSource()..answers.add((body: _list, failure: null));
      final container = _container(source);
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await container.read(trafficPolicyControllerProvider.future);

      await controller.addRuleSource(
        name: 'Public',
        source: const RuleSource(
          url: 'https://example.org/list.txt',
          direction: RuleDirection.bypass,
        ),
      );

      final policy = container.read(trafficPolicyControllerProvider).value!;
      final group = policy.groups.single;
      expect(group.name, 'Public');
      expect(group.isFetched, isTrue);
      expect(group.source?.failure, isNull);
      expect(group.source?.updatedAt, isNotNull);
      expect(group.source?.lists, [_listed.description]);
      expect(policy.rulesOf(group.id).map((rule) => rule.value), [
        _listed.description.digest,
        '203.0.113.0/24',
      ]);
      expect(policy.rulesOf(group.id).first.kind, RuleKind.list);
      expect(policy.rulesOf(group.id).first.table, _listed.tableDigest);
      expect(
        policy
            .rulesOf(group.id)
            .every((rule) => rule.direction == RuleDirection.bypass),
        isTrue,
      );
      expect(
        await RuleListStore(() async => _files)
            .read(_listed.description.digest),
        _listed.file,
      );
      expect(
        await ProviderGeoTablesStore(() async => _files)
            .read((kind: RuleKind.geosite, digest: _listed.tableDigest)),
        _listed.table,
      );
    });

    test(
      'the exceptions of an AdBlock list go the other way, second',
      () async {
        final source = _FakeSource()
          ..answers.add((
            body: '||ads.example^\n@@||good.ads.example^\n',
            failure: null,
          ));
        final container = _container(source);
        await container.read(trafficPolicyControllerProvider.future);

        await container
            .read(trafficPolicyControllerProvider.notifier)
            .addRuleSource(
              name: 'Blocked',
              source: const RuleSource(
                url: 'https://example.org/adblock.txt',
                direction: RuleDirection.block,
              ),
            );

        final policy = container.read(trafficPolicyControllerProvider).value!;
        final group = policy.groups.single;
        expect(
          policy
              .rulesOf(group.id)
              .map((rule) => (rule.kind, rule.value, rule.direction)),
          [
            (RuleKind.list, _digestOfZone('ads.example'), RuleDirection.block),
            (
              RuleKind.list,
              _digestOfZone('good.ads.example'),
              RuleDirection.tunnel,
            ),
          ],
        );
        expect(group.source?.lists.map((file) => file.digest), [
          _digestOfZone('ads.example'),
          _digestOfZone('good.ads.example'),
        ]);
      },
    );

    test('a list past the cap of the policy fits in its file', () async {
      final body = [
        for (var index = 0; index <= ruleSourceMaxRules; index++)
          'site$index.example',
      ].join('\n');
      final source = _FakeSource()..answers.add((body: body, failure: null));
      final container = _container(source);
      await container.read(trafficPolicyControllerProvider.future);

      final added = await container
          .read(trafficPolicyControllerProvider.notifier)
          .addRuleSource(
            name: 'Large',
            source: const RuleSource(
              url: 'https://example.org/large.txt',
              direction: RuleDirection.bypass,
            ),
          );

      expect(added, isA<Success<void>>());
      final policy = container.read(trafficPolicyControllerProvider).value!;
      final group = policy.groups.single;
      expect(group.source?.failure, isNull);
      expect(group.source?.lists.single.entries, ruleSourceMaxRules + 1);
      expect(policy.rulesOf(group.id), hasLength(1));
    });

    test('a list fetched again unchanged writes no file anew', () async {
      final source = _FakeSource()
        ..answers.addAll([
          (body: _list, failure: null),
          (body: _list, failure: null),
        ]);
      final container = _container(source);
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await container.read(trafficPolicyControllerProvider.future);
      await controller.addRuleSource(
        name: 'Public',
        source: const RuleSource(
          url: 'https://example.org/list.txt',
          direction: RuleDirection.bypass,
        ),
      );
      final file = File(
        '${_files.path}/${RuleListStore.directoryName}/'
        '${RuleListStore.fileName(_listed.description.digest)}',
      );
      final long = DateTime(2026);
      file.setLastModifiedSync(long);

      await controller.refreshSource(
        container.read(trafficPolicyControllerProvider).value!.groups.single,
      );

      expect(file.lastModifiedSync(), long);
    });

    test('a list fetched again puts back the files gone bad', () async {
      final source = _FakeSource()
        ..answers.addAll([
          (body: _list, failure: null),
          (body: _list, failure: null),
        ]);
      final container = _container(source);
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await container.read(trafficPolicyControllerProvider.future);
      await controller.addRuleSource(
        name: 'Public',
        source: const RuleSource(
          url: 'https://example.org/list.txt',
          direction: RuleDirection.bypass,
        ),
      );
      final digest = _listed.description.digest;
      for (final directory in _files.listSync().cast<Directory>()) {
        for (final file in directory.listSync().cast<File>()) {
          file.writeAsBytesSync([1, 2, 3]);
        }
      }
      container.listen(ruleListIndexProvider(digest), (_, _) {});
      expect(await container.read(ruleListIndexProvider(digest).future), null);

      await controller.refreshSource(
        container.read(trafficPolicyControllerProvider).value!.groups.single,
      );

      expect(
        await RuleListStore(() async => _files).read(digest),
        _listed.file,
      );
      expect(
        await ProviderGeoTablesStore(() async => _files)
            .read((kind: RuleKind.geosite, digest: _listed.tableDigest)),
        _listed.table,
      );
      expect(
        await container.read(ruleListIndexProvider(digest).future),
        isNotNull,
      );
    });

    test('a list that cannot be kept leaves the last one in force', () async {
      final source = _FakeSource()..answers.add((body: _list, failure: null));
      final container = _container(source, filesKept: false);
      await container.read(trafficPolicyControllerProvider.future);

      final added = await container
          .read(trafficPolicyControllerProvider.notifier)
          .addRuleSource(
            name: 'Public',
            source: const RuleSource(
              url: 'https://example.org/list.txt',
              direction: RuleDirection.bypass,
            ),
          );

      expect(added, isA<Failure<void>>());
      final policy = container.read(trafficPolicyControllerProvider).value!;
      expect(policy.groups.single.source?.updatedAt, isNull);
      expect(policy.rules, isEmpty);
    });

    test('a fresh list reaches the copy a profile holds of it', () async {
      final source = _FakeSource()..answers.add((body: _list, failure: null));
      final container = _container(source, profiles: InMemorySecureStore());
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      final profiles = container.read(
        settingsProfilesControllerProvider.notifier,
      );
      await container.read(trafficPolicyControllerProvider.future);
      await controller.addRuleSource(
        name: 'Public',
        source: const RuleSource(
          url: 'https://example.org/list.txt',
          direction: RuleDirection.bypass,
        ),
      );
      final created = await profiles.create('Abroad');
      final profile = (created as Success<SettingsProfile>).value;
      await container
          .read(profileDraftsProvider.notifier)
          .setSectionOwned(
            profile.id,
            ProfileSection.rules,
            own: true,
            standard: container.read(standardTrafficPolicyProvider).session,
            standardNetwork: const SessionNetwork(),
          );

      source.answers.add((body: 'fresh.example', failure: null));
      final group = container
          .read(trafficPolicyControllerProvider)
          .value!
          .groups
          .single;
      await controller.refreshSource(group);

      final copy = container
          .read(settingsProfilesControllerProvider)
          .value
          ?.byId(profile.id)
          ?.rules;
      expect(copy?.rules.map((rule) => rule.value), [
        _digestOfZone('fresh.example'),
      ]);
    });

    test('a fetch that fails keeps the rules it brought last time', () async {
      final source = _FakeSource()
        ..answers.addAll([
          (body: _list, failure: null),
          (body: null, failure: RuleSourceFailure.refused),
        ]);
      final container = _container(source);
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await container.read(trafficPolicyControllerProvider.future);

      await controller.addRuleSource(
        name: 'Public',
        source: const RuleSource(
          url: 'https://example.org/list.txt',
          direction: RuleDirection.bypass,
        ),
      );
      final first = container.read(trafficPolicyControllerProvider).value!;
      final fetchedAt = first.groups.single.source!.updatedAt;

      await controller.refreshSource(first.groups.single);

      final policy = container.read(trafficPolicyControllerProvider).value!;
      final group = policy.groups.single;
      expect(group.source?.failure, RuleSourceFailure.refused);
      expect(group.source?.updatedAt, fetchedAt);
      expect(policy.rulesOf(group.id), hasLength(2));
    });

    test('an older answer arriving last does not undo a newer list', () async {
      final source = _FakeSource()..answers.add((body: _list, failure: null));
      final container = _container(source);
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await container.read(trafficPolicyControllerProvider.future);
      await controller.addRuleSource(
        name: 'Public',
        source: const RuleSource(
          url: 'https://example.org/list.txt',
          direction: RuleDirection.bypass,
        ),
      );
      RuleGroup group() =>
          container.read(trafficPolicyControllerProvider).value!.groups.single;

      final slow = source.heldOnce = Completer<FetchedList>();
      final background = controller.refreshSource(group(), automatic: true);
      await pumpEventQueue();
      source.answers.add((body: 'fresh.example', failure: null));
      await controller.refreshSource(group());
      final freshAt = group().source?.updatedAt;
      slow.complete((body: _list, failure: null));
      await background;

      final policy = container.read(trafficPolicyControllerProvider).value!;
      expect(policy.rulesOf(group().id).map((rule) => rule.value), [
        _digestOfZone('fresh.example'),
      ]);
      expect(group().source?.updatedAt, freshAt);
    });

    test('a rule switched off by hand stays off through a fetch', () async {
      final source = _FakeSource()
        ..answers.addAll([
          (body: _list, failure: null),
          (body: _list, failure: null),
        ]);
      final container = _container(source);
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await container.read(trafficPolicyControllerProvider.future);

      await controller.addRuleSource(
        name: 'Public',
        source: const RuleSource(
          url: 'https://example.org/list.txt',
          direction: RuleDirection.bypass,
        ),
      );
      final group = container
          .read(trafficPolicyControllerProvider)
          .value!
          .groups
          .single;
      final rule = container
          .read(trafficPolicyControllerProvider)
          .value!
          .rulesOf(group.id)
          .first;
      await controller.toggleRule(rule, enabled: false);

      await controller.refreshSource(group);

      final rules = container
          .read(trafficPolicyControllerProvider)
          .value!
          .rulesOf(group.id);
      expect(rules.firstWhere((entry) => entry == rule).enabled, isFalse);
      expect(rules.where((entry) => entry.enabled), hasLength(1));
    });

    test(
      'a list switched off stays off through a fetch that changes it',
      () async {
        final source = _FakeSource()
          ..answers.addAll([
            (body: _list, failure: null),
            (body: '$_list\nmore.example\n', failure: null),
          ]);
        final container = _container(source);
        final controller = container.read(
          trafficPolicyControllerProvider.notifier,
        );
        await container.read(trafficPolicyControllerProvider.future);
        await controller.addRuleSource(
          name: 'Public',
          source: const RuleSource(
            url: 'https://example.org/list.txt',
            direction: RuleDirection.bypass,
          ),
        );
        final policy = container.read(trafficPolicyControllerProvider).value!;
        final group = policy.groups.single;
        await controller.toggleRule(
          policy.rulesOf(group.id).first,
          enabled: false,
        );

        await controller.refreshSource(group);

        final list = container
            .read(trafficPolicyControllerProvider)
            .value!
            .rulesOf(group.id)
            .first;
        expect(list.kind, RuleKind.list);
        expect(list.value, isNot(_listed.description.digest));
        expect(list.enabled, isFalse);
      },
    );

    test('a list with nothing readable in it is a failure', () async {
      final source = _FakeSource()
        ..answers.addAll([
          (body: _list, failure: null),
          (body: '# nothing but a comment\n', failure: null),
        ]);
      final container = _container(source);
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await container.read(trafficPolicyControllerProvider.future);

      await controller.addRuleSource(
        name: 'Public',
        source: const RuleSource(
          url: 'https://example.org/list.txt',
          direction: RuleDirection.bypass,
        ),
      );
      await controller.refreshSource(
        container.read(trafficPolicyControllerProvider).value!.groups.single,
      );

      final policy = container.read(trafficPolicyControllerProvider).value!;
      expect(
        policy.groups.single.source?.failure,
        RuleSourceFailure.unreadable,
      );
      expect(policy.rulesOf(policy.groups.single.id), hasLength(2));
    });

    test('only a list whose interval has run out is fetched again', () async {
      final source = _FakeSource()
        ..answers.addAll([
          (body: _list, failure: null),
          (body: _list, failure: null),
        ]);
      final container = _container(source);
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await container.read(trafficPolicyControllerProvider.future);

      await controller.addRuleSource(
        name: 'Fresh',
        source: const RuleSource(
          url: 'https://example.org/fresh.txt',
          direction: RuleDirection.bypass,
        ),
      );
      await controller.addRuleSource(
        name: 'By hand',
        source: const RuleSource(
          url: 'https://example.org/manual.txt',
          direction: RuleDirection.bypass,
          schedule: RuleSourceSchedule.manual,
        ),
      );
      expect(source.asked, hasLength(2));

      await controller.refreshStaleSources();

      expect(source.asked, hasLength(2));
    });

    test('deleting the category takes its rules with it', () async {
      final source = _FakeSource()..answers.add((body: _list, failure: null));
      final container = _container(source);
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await container.read(trafficPolicyControllerProvider.future);

      await controller.addRuleSource(
        name: 'Public',
        source: const RuleSource(
          url: 'https://example.org/list.txt',
          direction: RuleDirection.bypass,
        ),
      );
      await controller.applyRuleEdit(
        GroupRemoval(
          container
              .read(trafficPolicyControllerProvider)
              .value!
              .groups
              .single
              .id,
        ),
      );

      final policy = container.read(trafficPolicyControllerProvider).value!;
      expect(policy.groups, isEmpty);
      expect(policy.rules, isEmpty);
    });
  });

  group('a list kept in the policy before lists became files', () {
    final group = RuleGroup.named(
      'Public',
      source: RuleSource(
        url: 'https://example.org/list.txt',
        direction: RuleDirection.bypass,
        updatedAt: DateTime(2026, 12, 1),
      ),
    );
    InMemorySecureStore stored() => InMemorySecureStore(
      entries: {
        PolicyKeys.policy: encodeTrafficPolicy(
          TrafficPolicy(
            groups: [group],
            rules: [
              for (final (kind, value) in [
                (RuleKind.zone, 'example.ru'),
                (RuleKind.zone, 'zone.example'),
                (RuleKind.ip, '203.0.113.0/24'),
              ])
                TrafficRule(
                  kind: kind,
                  value: value,
                  direction: RuleDirection.bypass,
                  groupId: group.id,
                ),
            ],
          ),
        ),
      },
    );

    Future<bool> moved(ProviderContainer container) => pollUntil(
      const Duration(seconds: 5),
      const Duration(milliseconds: 5),
      () =>
          container
              .read(trafficPolicyControllerProvider)
              .value
              ?.rules
              .any((rule) => rule.kind == RuleKind.list) ??
          false,
    );

    test('moves into a file on the first read, with no fetch', () async {
      final source = _FakeSource();
      final container = _container(source, policy: stored());

      await container.read(trafficPolicyControllerProvider.future);

      expect(await moved(container), isTrue);
      final policy = container.read(trafficPolicyControllerProvider).value!;
      expect(policy.rulesOf(group.id).map((rule) => rule.value), [
        _listed.description.digest,
        '203.0.113.0/24',
      ]);
      expect(policy.groups.single.source?.lists, [_listed.description]);
      expect(policy.groups.single.source?.updatedAt, DateTime(2026, 12, 1));
      expect(
        await RuleListStore(() async => _files)
            .read(_listed.description.digest),
        _listed.file,
      );
      expect(source.asked, isEmpty);
    });

    test('moves once', () async {
      final store = stored();
      final container = _container(_FakeSource(), policy: store);
      await container.read(trafficPolicyControllerProvider.future);
      expect(await moved(container), isTrue);
      final saves = store.saves;

      container.invalidate(trafficPolicyControllerProvider);
      await container.read(trafficPolicyControllerProvider.future);
      await pumpEventQueue();

      expect(store.saves, saves);
    });

    Future<void> tidy(ProviderContainer container) async {
      await container.read(ruleListFilesProvider.notifier).upkeep();
      await (container.read(
        providerGeoTablesControllerProvider.notifier,
      )..stored(const [])).upkeep(const []);
    }

    Future<bool> filesAreHere() async {
      final list = await RuleListStore(() async => _files).held();
      final tables = await ProviderGeoTablesStore(() async => _files).held();
      return list.contains(_listed.description.digest) &&
          tables.contains((
            kind: RuleKind.geosite,
            digest: _listed.tableDigest,
          ));
    }

    for (final kept in [true, false]) {
      test('stays through an upkeep while the policy is being written, which '
          '${kept ? 'succeeds' : 'fails'}', () async {
        final written = Completer<void>();
        final store = stored()
          ..writesHeldBy = written.future
          ..saveFailure = kept
              ? null
              : const StorageFailure(StorageFailureReason.writeFailed);
        final container = _container(
          _FakeSource(),
          policy: store,
          profiles: InMemorySecureStore(),
        );
        await container.read(trafficPolicyControllerProvider.future);
        expect(
          await pollUntil(
            const Duration(seconds: 5),
            const Duration(milliseconds: 5),
            () => store.saves > 0,
          ),
          isTrue,
        );

        await tidy(container);
        expect(await filesAreHere(), isTrue);

        written.complete();
        if (kept) expect(await moved(container), isTrue);
        await pumpEventQueue();
        await tidy(container);
        expect(await filesAreHere(), kept);
      });
    }

    test('stays in force where no file can be kept', () async {
      final container = _container(
        _FakeSource(),
        policy: stored(),
        filesKept: false,
      );

      await container.read(trafficPolicyControllerProvider.future);
      await pumpEventQueue();

      final policy = container.read(trafficPolicyControllerProvider).value!;
      expect(policy.rulesOf(group.id), hasLength(3));
      expect(policy.groups.single.source?.lists, isEmpty);
    });
  });

  group('when a list is due', () {
    final DateTime now = DateTime(2026, 9, 6, 12);

    test('one that never arrived is due at once', () {
      const source = RuleSource(
        url: 'https://example.org/list.txt',
        direction: RuleDirection.bypass,
      );

      expect(source.isStale(now), isTrue);
    });

    test('one fetched inside its interval is not', () {
      final source = RuleSource(
        url: 'https://example.org/list.txt',
        direction: RuleDirection.bypass,
        updatedAt: now.subtract(const Duration(hours: 23)),
      );

      expect(source.isStale(now), isFalse);
      expect(
        source
            .copyWith(updatedAt: now.subtract(const Duration(hours: 25)))
            .isStale(now),
        isTrue,
      );
    });

    test('one fetched and not taken counts from that fetch', () {
      final source = RuleSource(
        url: 'https://example.org/list.txt',
        direction: RuleDirection.bypass,
        updatedAt: now.subtract(const Duration(days: 3)),
      );

      expect(
        source.isStale(now, checkedAt: now.subtract(const Duration(hours: 1))),
        isFalse,
      );
      expect(
        source.isStale(now, checkedAt: now.subtract(const Duration(days: 2))),
        isTrue,
      );
    });

    test('one nobody scheduled is never due', () {
      const source = RuleSource(
        url: 'https://example.org/list.txt',
        direction: RuleDirection.bypass,
        schedule: RuleSourceSchedule.manual,
      );

      expect(source.isStale(now), isFalse);
    });
  });

  /// Nothing is queued, so every fetch fails and the list stays due.
  group('sweeping the lists that are due', () {
    const RuleSource daily = RuleSource(
      url: 'https://example.org/list.txt',
      direction: RuleDirection.bypass,
    );

    test('two sweeps at once are one sweep', () async {
      final source = _FakeSource();
      final container = _container(source);
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await container.read(trafficPolicyControllerProvider.future);
      await controller.addRuleSource(name: 'Public', source: daily);

      await Future.wait([
        controller.refreshStaleSources(),
        controller.refreshStaleSources(),
      ]);

      expect(source.asked, hasLength(2));
    });

    test('the tick brings a list over without a restart', () async {
      final source = _FakeSource();
      final container = _container(
        source,
        tick: const Duration(milliseconds: 20),
      );
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await container.read(trafficPolicyControllerProvider.future);
      await controller.addRuleSource(name: 'Public', source: daily);

      container.read(listUpkeepProvider.notifier).start();

      expect(await _ticked(source), isTrue);
    });

    test('without one wired the sweep happens once and stops', () async {
      final source = _FakeSource();
      final container = _container(source);
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await container.read(trafficPolicyControllerProvider.future);
      await controller.addRuleSource(name: 'Public', source: daily);

      container.read(listUpkeepProvider.notifier).start();
      await pollUntil(
        const Duration(seconds: 5),
        const Duration(milliseconds: 5),
        () => source.asked.length >= 2,
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(source.asked, hasLength(2));
    });

    test('a sweep whose container goes mid-fetch stops quietly', () async {
      final source = _FakeSource();
      final container = _container(source);
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await container.read(trafficPolicyControllerProvider.future);
      await controller.addRuleSource(name: 'First', source: daily);
      await controller.addRuleSource(name: 'Second', source: daily);
      source.asked.clear();

      source.held = Completer<FetchedList>();
      final sweep = controller.refreshStaleSources();
      await pollUntil(
        const Duration(seconds: 5),
        const Duration(milliseconds: 5),
        () => source.asked.isNotEmpty,
      );
      container.dispose();
      source.held?.complete((body: _list, failure: null));

      await sweep;
      expect(source.asked, hasLength(1), reason: 'the second list was asked');
    });

    test('the tick goes away with the container that held it', () async {
      final source = _FakeSource();
      final container = _container(
        source,
        tick: const Duration(milliseconds: 20),
      );
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await container.read(trafficPolicyControllerProvider.future);
      await controller.addRuleSource(name: 'Public', source: daily);

      container.read(listUpkeepProvider.notifier).start();
      expect(await _ticked(source), isTrue);
      container.dispose();
      final asked = source.asked.length;
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(source.asked, hasLength(asked));
    });
  });

  group('the address of a list', () {
    test('https and nothing else', () {
      expect(ruleSourceUrl('https://example.org/list.txt'), isNotNull);
      expect(ruleSourceUrl('  https://example.org/list.txt '), isNotNull);
      expect(ruleSourceUrl('http://example.org/list.txt'), isNull);
      expect(ruleSourceUrl('file:///etc/hosts'), isNull);
      expect(ruleSourceUrl('example.org/list.txt'), isNull);
      expect(ruleSourceUrl('https:///list.txt'), isNull);
      expect(ruleSourceUrl(''), isNull);
    });
  });

  group('a list fetched only through the tunnel', () {
    const RuleSource viaTunnel = RuleSource(
      url: 'https://example.org/list.txt',
      direction: RuleDirection.bypass,
      viaTunnel: true,
    );

    test('the button says so when the tunnel is down', () async {
      final source = _FakeSource()..answers.add((body: _list, failure: null));
      final container = _container(source, tunnelUp: false);
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await container.read(trafficPolicyControllerProvider.future);

      await controller.addRuleSource(name: 'Public', source: viaTunnel);

      expect(source.asked, isEmpty);
      final group = container
          .read(trafficPolicyControllerProvider)
          .value!
          .groups
          .single;
      expect(group.source?.failure, RuleSourceFailure.notConnected);
    });

    test('the sweep at start-up passes it over in silence', () async {
      final source = _FakeSource()..answers.add((body: _list, failure: null));
      final container = _container(source, tunnelUp: false);
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await container.read(trafficPolicyControllerProvider.future);
      await controller.addRuleSource(
        name: 'Public',
        source: viaTunnel.copyWith(clearFailure: true),
      );

      await controller.refreshStaleSources();

      expect(source.asked, isEmpty);
    });

    test('with the tunnel up it is fetched like any other', () async {
      final source = _FakeSource()..answers.add((body: _list, failure: null));
      final container = _container(source);
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await container.read(trafficPolicyControllerProvider.future);

      await controller.addRuleSource(name: 'Public', source: viaTunnel);

      expect(source.asked, hasLength(1));
      final group = container
          .read(trafficPolicyControllerProvider)
          .value!
          .groups
          .single;
      expect(group.source?.failure, isNull);
      expect(group.source?.viaTunnel, isTrue);
    });
  });

  group('checking an address before it becomes a category', () {
    late AppLocalizations l10n;

    setUpAll(() async {
      l10n = await AppLocalizations.delegate.load(const Locale('en'));
    });

    test('a list that reads says how many rules and of which kinds', () async {
      final preview = await previewRuleSource(
        (body: _list, failure: null),
        direction: RuleDirection.bypass,
        l10n: l10n,
      );

      expect(preview.failure, isNull);
      expect(preview.summary, l10n.splitRuleCount(3));
      expect(preview.kinds, '1 × Address · 2 × Zone');
    });

    test('lines that could not be read are counted beside them', () async {
      final preview = await previewRuleSource(
        (body: 'example.ru\nnodot\n||wild.*.example\n', failure: null),
        direction: RuleDirection.bypass,
        l10n: l10n,
      );

      expect(preview.summary, contains(l10n.splitRulesSkipped(2)));
    });

    test('nothing readable in it is a failure and not an empty list', () async {
      final preview = await previewRuleSource(
        (body: '# only a comment\n', failure: null),
        direction: RuleDirection.bypass,
        l10n: l10n,
      );

      expect(preview.summary, isNull);
      expect(preview.failure, l10n.splitSourceFailureUnreadable);
    });

    test('a fetch that failed says why in the same words', () async {
      final preview = await previewRuleSource(
        (body: null, failure: RuleSourceFailure.refused),
        direction: RuleDirection.bypass,
        l10n: l10n,
      );

      expect(preview.failure, l10n.splitSourceFailureRefused);
    });
  });
}
