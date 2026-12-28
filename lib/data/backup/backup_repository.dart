import 'dart:convert';

import '../../app/theme/look_themes_merge.dart';
import '../../core/digest.dart';
import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/collections.dart';
import '../../core/result.dart';
import '../../domain/icons/chosen_icon.dart';
import '../../domain/server/server_catalog.dart';
import '../../domain/settings/settings_profile.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_policy_edits.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../config/json_read.dart';
import '../config/saved_awg_sets.dart';
import '../config/saved_xray_sets.dart';
import '../icons/icon_images_repository.dart';
import '../config/server_catalog_codec.dart';
import '../config/server_codec.dart';
import '../network/trusted_networks_codec.dart';
import '../network/trusted_networks_repository.dart';
import '../settings/preference_stores.dart';
import '../settings/settings_profiles_codec.dart';
import '../storage/chosen_file_store.dart';

import '../storage/secure_store.dart';
import '../subscription/provider_rules_repository.dart';
import '../traffic/traffic_policy_codec.dart';
import 'local_copies.dart';

const AppLogger _logger = AppLogger('backup');

/// What a restore can take or leave, one by one.
enum BackupSection {
  servers,
  rules,
  apps,
  dns,
  killSwitch,

  /// The profiles and what they are given to, Verqis only.
  profiles,
  trustedNetworks,

  /// The saved AmneziaWG and XRay sets, both at once.
  settingSets,

  /// The tiles over the settings' groups, Verqis only.
  settingsTiles,

  /// How the app looks, Verqis only.
  look,

  /// The wallpaper picture and the interface font, apart from [look] for
  /// their weight.
  lookFiles;

  PolicySection? get ofPolicy => switch (this) {
    rules => PolicySection.rules,
    apps => PolicySection.apps,
    dns => PolicySection.dns,
    killSwitch => PolicySection.killSwitch,
    servers ||
    profiles ||
    trustedNetworks ||
    settingSets ||
    settingsTiles ||
    look ||
    lookFiles => null,
  };
}

/// The sections a partial export carries, all when the key is absent. A policy
/// holds every part either way, so only this tells a part left out from one
/// exported as new.
const String backupSectionsKey = 'Verqis/backupSections';

Set<BackupSection> heldSections(Map<String, Object?> entries) =>
    switch (entries[backupSectionsKey]) {
      final List<Object?> names => {
        for (final section in BackupSection.values)
          if (names.contains(section.name)) section,
      },
      _ => {...BackupSection.values},
    };

/// What a restore of [entries] limited to [sections] writes.
Set<BackupSection> sectionsTaken(
  Map<String, Object?> entries,
  Set<BackupSection> sections,
) => sections.intersection(heldSections(entries));

/// The sections a reset wrote before [failure] stopped it, all of them
/// without one.
typedef SectionsReset = ({Set<BackupSection> reset, AppFailure? failure});

/// What a backup holds, counted the way the restore question names it.
typedef BackupContents = ({
  Set<BackupSection> held,
  int servers,
  List<TrafficRule> rules,
  int names,
  int addresses,

  /// Categories filled from a list, which a backup carries without the list.
  int sources,
  int apps,
  bool policy,
  int profiles,
  int trustedNetworks,
  int settingSets,
  int settingsTiles,
  int look,
  int lookFiles,
});

BackupContents describeBackup(Map<String, Object?> entries) {
  final (readable, _) = BackupRepository._withoutLaterFormats(entries);
  final policy = readStoredPolicy({
    for (final entry in entries.entries)
      if (BackupRepository._ownerOf(entry.key) == _Owner.policy)
        entry.key: entry.value,
  });
  return (
    held: heldSections(entries),
    servers: readObjectList(readable, StorageKeys.serversList).length,
    rules: policy.rules,
    names: policy.rules.where((rule) => rule.kind.aboutAName).length,
    addresses: policy.rules.where((rule) => !rule.kind.aboutAName).length,
    sources: policy.groups.where((group) => group.source != null).length,
    apps:
        policy.appPackages.length +
        policy.appPaths.length +
        policy.blockedAppPackages.length +
        policy.blockedAppPaths.length,
    policy: entries.keys.any(
      (key) => BackupRepository._ownerOf(key) == _Owner.policy,
    ),
    profiles: readStoredProfiles(entries).profiles.length,
    trustedNetworks: decodeTrustedNetworks(
      readObject(entries, NetworkKeys.trustedNetworks),
    ).length,
    settingSets: SavedAwgSets.countIn(entries) + SavedXraySets.countIn(entries),
    settingsTiles: readStringList(entries, settingsTilesBackupKey).length,
    look: readObject(entries, lookBackupKey).length,
    lookFiles: lookFileKeys.where(entries.containsKey).length,
  );
}

/// One flat document, as the original writes it, gathered from several stores.
final class BackupRepository {
  BackupRepository({
    required this.servers,
    required this.policy,
    required this.profiles,
    required this.networks,
    required this.icons,
    required this.awgSets,
    required this.xraySets,
    required this.providerRules,
    required this.tiles,
    required this.look,
    required this.lookFiles,
    required this.copies,
    this.now = DateTime.now,
  });

  final SecureStore servers;
  final SecureStore policy;
  final SecureStore profiles;
  final SecureStore networks;

  /// Pictures chosen as icons, each goes with a section that wears it.
  final SecureStore icons;
  final SecureStore awgSets;
  final SecureStore xraySets;

  /// The accepted sets of the subscriptions, they go wherever the servers go.
  final SecureStore providerRules;
  final SecureStore tiles;
  final SecureStore look;
  final SecureStore lookFiles;
  final LocalCopies copies;
  final DateTime Function() now;

  /// The copy kept before a replacing restore that failed, and the digest of
  /// what that restore left stored.
  ({DateTime copy, String left})? _halfRestored;

  /// [fetchedLists] keeps each fetched category's list rules, for an export
  /// that writes the lists out in full.
  Future<Result<Map<String, Object?>>> collect({
    Set<BackupSection> sections = const {...BackupSection.values},
    bool fetchedLists = false,
  }) async {
    final collected = <String, Object?>{};
    for (final (store, owner) in _stores) {
      if (!_wanted(owner, sections)) continue;
      switch (await store.load()) {
        case Success(:final value):
          collected.addAll(value);
        case Failure(:final failure):
          return Result.failure(failure);
      }
    }
    final stored = readStoredPolicy(collected);
    final storedProfiles = readStoredProfiles(collected);
    final worn = _picturesWorn(
      collected,
      sections,
      policy: stored,
      profiles: storedProfiles,
    );
    collected.removeWhere(
      (key, _) => _ownerOf(key) == _Owner.icons && !worn.contains(key),
    );

    final whole = sections.length == BackupSection.values.length;
    final parts = whole ? const <PolicySection>{} : _policyPartsOf(sections);
    // The files of a fetched list stay behind, so it is fetched wherever it lands.
    final carried = fetchedLists ? stored : stored.withoutFetchedLists();
    return Result.success({
      ...collected,
      if (parts.isNotEmpty)
        PolicyKeys.policy: encodeTrafficPolicy(
          readStoredPolicy(const {}).withSectionsOf(carried, parts),
        )
      else if (!fetchedLists && collected.containsKey(PolicyKeys.policy))
        PolicyKeys.policy: encodeTrafficPolicy(carried),
      if (!fetchedLists && collected.containsKey(settingsProfilesKey))
        ...storedProfilesDocument(_withoutFetchedLists(storedProfiles)),
      if (!whole)
        backupSectionsKey: [
          for (final section in BackupSection.values)
            if (sections.contains(section)) section.name,
        ],
    });
  }

  static SettingsProfiles _withoutFetchedLists(SettingsProfiles profiles) =>
      SettingsProfiles(
        profiles: [
          for (final profile in profiles.profiles)
            switch (profile.rules) {
              final rules? => profile.copyWith(
                rules: TrafficPolicy.of(session: SessionPolicy(rules: rules))
                    .withoutFetchedLists()
                    .session
                    .rules,
              ),
              null => profile,
            },
        ],
        servers: profiles.servers,
        groups: profiles.groups,
      );

  /// A failure is only logged: the copy is a safety net, not a precondition.
  Future<void> keepCopy(LocalCopyReason reason, {String? subject}) async {
    await _keepCopy(reason, await _collectForCopy(), subject: subject);
  }

  /// Several copies are kept, so the wallpaper files stay out of them.
  Future<Result<Map<String, Object?>>> _collectForCopy() => collect(
    sections: {...BackupSection.values}..remove(BackupSection.lookFiles),
  );

  /// When the copy was taken, null without one.
  Future<DateTime?> _keepCopy(
    LocalCopyReason reason,
    Result<Map<String, Object?>> collected, {
    String? subject,
  }) async {
    final takenAt = now();
    final kept = switch (collected) {
      Failure(:final failure) => Result<void>.failure(failure),
      Success(:final value) => await copies.add(
        LocalCopy(
          takenAt: takenAt,
          reason: reason,
          subject: subject,
          entries: value,
        ),
      ),
    };
    if (kept case Failure(:final failure)) {
      _logger.warning('No local copy was kept before ${reason.name}', failure);
      return null;
    }
    return takenAt;
  }

  /// The copy a replacing restore can be undone with. A retry over exactly what
  /// the failed one left takes no copy of its own while the first is still kept.
  Future<DateTime?> _copyBeforeReplacing() async {
    final collected = await _collectForCopy();
    final half = _halfRestored;
    if (half != null &&
        _digestOf(collected) == half.left &&
        await _isKept(half.copy)) {
      return half.copy;
    }
    return _keepCopy(LocalCopyReason.restoreReplaced, collected);
  }

  Future<bool> _isKept(DateTime copy) async => switch (await copies.read()) {
    Success(:final value) => value.any(
      (kept) => kept.takenAt.isAtSameMomentAs(copy),
    ),
    Failure() => false,
  };

  static String? _digestOf(Result<Map<String, Object?>> collected) =>
      switch (collected) {
        Success(:final value) => sha256Hex(utf8.encode(jsonEncode(value))),
        Failure() => null,
      };

  Future<Result<void>> deleteCopies(Iterable<LocalCopy> removed) =>
      copies.remove(removed);

  Future<Result<void>> putBackCopies(Iterable<LocalCopy> removed) =>
      copies.putBack(removed);

  /// Without [replace], lists gain what they lack and single values stay.
  /// [keepRule] narrows the file's rules, new ones without a category go under
  /// [into]. Succeeds with the count of servers skipped for a later version.
  Future<Result<int>> restore(
    Map<String, Object?> entries, {
    required bool replace,
    Set<BackupSection> sections = const {...BackupSection.values},
    bool Function(TrafficRule rule)? keepRule,
    RuleGroup? into,
  }) async {
    final (known, skipped) = _withoutLaterFormats(entries);
    final readable = _withStoredIds(known);
    if (skipped > 0) {
      _logger.warning('Left out $skipped servers of a later format version');
    }

    final taken = sectionsTaken(entries, sections);
    final policySections = _policyPartsOf(taken);
    final copy = replace ? await _copyBeforeReplacing() : null;
    _halfRestored = null;
    final worn = _picturesWorn(
      readable,
      taken,
      policy: readStoredPolicy(readable),
      profiles: readStoredProfiles(readable),
    );
    for (final (store, owner) in _stores) {
      if (!_wanted(owner, taken)) continue;

      final incoming = <String, Object?>{
        for (final entry in readable.entries)
          if (entry.key != backupSectionsKey &&
              _ownerOf(entry.key) == owner &&
              (owner != _Owner.icons || worn.contains(entry.key)))
            entry.key: entry.value,
      };
      // A file from before the tiles holds none, replacing would empty ours.
      if ((owner == _Owner.tiles ||
              owner == _Owner.look ||
              owner == _Owner.lookFiles) &&
          incoming.isEmpty) {
        continue;
      }

      // Pictures always merge: a kept section may wear one the file lacks.
      final Result<void> written =
          replace && owner != _Owner.policy && owner != _Owner.icons
          ? await store.save(incoming)
          : switch (await store.update(
              (value) => switch (owner) {
                _Owner.servers => _mergeServers(value, incoming),
                _Owner.networks => _mergeNetworks(value, incoming),
                _Owner.profiles => _mergeProfiles(value, incoming),
                _Owner.icons => _keptOver(value, incoming),
                _Owner.awgSets => SavedAwgSets.merged(value, incoming),
                _Owner.xraySets => SavedXraySets.merged(value, incoming),
                _Owner.providerRules => _mergeProviderRules(value, incoming),
                _Owner.tiles || _Owner.lookFiles => _keptOver(value, incoming),
                _Owner.look => {
                  lookBackupKey: mergeLookThemes(
                    readObject(value, lookBackupKey),
                    readObject(incoming, lookBackupKey),
                  ),
                },
                _Owner.policy => _restorePolicy(
                  value,
                  incoming,
                  replace: replace,
                  sections: policySections,
                  keepRule: keepRule,
                  into: into,
                ),
              },
            )) {
              Success() => const Result.success(null),
              Failure(:final failure) => Result.failure(failure),
            };
      if (written case Failure(:final failure)) {
        if (copy != null) {
          final left = _digestOf(await _collectForCopy());
          if (left != null) _halfRestored = (copy: copy, left: left);
        }
        return Result.failure(failure);
      }
    }
    return Result.success(skipped);
  }

  /// [sections] as a new installation has them, a copy kept first unless
  /// [copyFirst] is off for a reset that already kept one. Servers are not a
  /// section this resets.
  Future<SectionsReset> resetSections(
    Set<BackupSection> sections, {
    bool copyFirst = true,
  }) async {
    assert(!sections.contains(BackupSection.servers), 'servers are not reset');
    final policySections = _policyPartsOf(sections);
    final resetsNetworks = sections.contains(BackupSection.trustedNetworks);
    final resetsProfiles = sections.contains(BackupSection.profiles);
    final done = <BackupSection>{};
    if (policySections.isEmpty && !resetsNetworks && !resetsProfiles) {
      return (reset: done, failure: null);
    }
    if (copyFirst) await keepCopy(LocalCopyReason.beforeReset);

    if (policySections.isNotEmpty) {
      final saved = await policy.update(
        (value) => {
          PolicyKeys.policy: encodeTrafficPolicy(
            readStoredPolicy(value)
                .withSectionsOf(readStoredPolicy(const {}), policySections),
          ),
        },
      );
      if (saved case Failure(:final failure)) {
        return (reset: done, failure: failure);
      }
      done.addAll(sections.where((section) => section.ofPolicy != null));
    }
    if (resetsNetworks) {
      // The servers chosen per network live beside them, not a section.
      final saved = await networks.update(
        (value) => {
          ...value,
          ...TrustedNetworksRepository.encode((
            trusted: const [],
            servers: TrustedNetworksRepository.decode(value).servers,
          )),
        },
      );
      if (saved case Failure(:final failure)) {
        return (reset: done, failure: failure);
      }
      done.add(BackupSection.trustedNetworks);
    }
    if (resetsProfiles) {
      final saved = await profiles.save(
        storedProfilesDocument(SettingsProfiles.empty),
      );
      if (saved case Failure(:final failure)) {
        return (reset: done, failure: failure);
      }
      done.add(BackupSection.profiles);
    }
    return (reset: done, failure: null);
  }

  /// A profile only in the file is taken, one here is kept. An assignment here
  /// wins over the file's.
  static Map<String, Object?> _mergeProfiles(
    Map<String, Object?> here,
    Map<String, Object?> incoming,
  ) {
    final mine = readStoredProfiles(here);
    final theirs = readStoredProfiles(incoming);
    return storedProfilesDocument(
      SettingsProfiles(
        profiles: [
          ...mine.profiles,
          for (final profile in theirs.profiles)
            if (mine.byId(profile.id) == null) profile,
        ],
        servers: {...theirs.servers, ...mine.servers},
        groups: {...theirs.groups, ...mine.groups},
      ),
    );
  }

  /// The file's sections over what is stored, read as the original's flat
  /// settings where it has no object of ours. A category of [into] that took
  /// nothing new is not left behind empty.
  static Map<String, Object?> _restorePolicy(
    Map<String, Object?> here,
    Map<String, Object?> incoming, {
    required bool replace,
    required Set<PolicySection> sections,
    required bool Function(TrafficRule rule)? keepRule,
    required RuleGroup? into,
  }) {
    final mine = readStoredPolicy(here);
    var theirs = readStoredPolicy(incoming);
    if (keepRule != null) theirs = theirs.onlyRulesWhere(keepRule);
    if (into != null) theirs = theirs.filedUnder(into);

    var restored = mine.withSectionsOf(
      replace ? theirs : mine.mergedWith(theirs),
      sections,
    );
    if (into != null && restored.rulesOf(into.id).isEmpty) {
      restored = restored.withoutGroup(into.id);
    }
    return <String, Object?>{PolicyKeys.policy: encodeTrafficPolicy(restored)};
  }

  static (Map<String, Object?>, int) _withoutLaterFormats(
    Map<String, Object?> entries,
  ) {
    final all = readObjectList(entries, StorageKeys.serversList);
    final readable = all.where(isSupportedFormatVersion).toList();
    final skipped = all.length - readable.length;
    if (skipped == 0) return (entries, 0);
    return ({...entries, StorageKeys.serversList: readable}, skipped);
  }

  /// A server the original wrote, or our copy for it, under the id it had there.
  static Map<String, Object?> _withStoredIds(Map<String, Object?> entries) {
    if (!entries.containsKey(StorageKeys.serversList)) return entries;
    return {
      ...entries,
      StorageKeys.serversList: [
        for (final server in readObjectList(entries, StorageKeys.serversList))
          if (readString(server, originalServerIdKey)?.trim()
              case final String id
              when id.isNotEmpty &&
                  readString(server, storedServerIdKey) == null)
            {...server, storedServerIdKey: id}..remove(originalServerIdKey)
          else
            server,
      ],
    };
  }

  static Set<PolicySection> _policyPartsOf(Set<BackupSection> sections) => {
    for (final section in sections)
      if (section.ofPolicy case final PolicySection part) part,
  };

  static bool _wanted(_Owner owner, Set<BackupSection> sections) =>
      switch (owner) {
        _Owner.servers ||
        _Owner.providerRules => sections.contains(BackupSection.servers),
        _Owner.icons => _pictureSections.any(sections.contains),
        _Owner.networks => sections.contains(BackupSection.trustedNetworks),
        _Owner.profiles => sections.contains(BackupSection.profiles),
        _Owner.policy => _policyPartsOf(sections).isNotEmpty,
        _Owner.awgSets ||
        _Owner.xraySets => sections.contains(BackupSection.settingSets),
        _Owner.tiles => sections.contains(BackupSection.settingsTiles),
        _Owner.look => sections.contains(BackupSection.look),
        _Owner.lookFiles => sections.contains(BackupSection.lookFiles),
      };

  List<(SecureStore, _Owner)> get _stores => [
    (servers, _Owner.servers),
    (policy, _Owner.policy),
    (profiles, _Owner.profiles),
    (networks, _Owner.networks),
    (icons, _Owner.icons),
    (awgSets, _Owner.awgSets),
    (xraySets, _Owner.xraySets),
    (providerRules, _Owner.providerRules),
    (tiles, _Owner.tiles),
    (look, _Owner.look),
    (lookFiles, _Owner.lookFiles),
  ];

  static _Owner _ownerOf(String key) => switch (key) {
    NetworkKeys.trustedNetworks => _Owner.networks,
    PolicyKeys.policy => _Owner.policy,
    settingsProfilesKey => _Owner.profiles,
    _ when SavedAwgSets.ownsKey(key) => _Owner.awgSets,
    _ when SavedXraySets.ownsKey(key) => _Owner.xraySets,
    ProviderRulesKeys.accepted => _Owner.providerRules,
    settingsTilesBackupKey => _Owner.tiles,
    lookBackupKey => _Owner.look,
    _ when lookFileKeys.contains(key) => _Owner.lookFiles,
    _ when key.startsWith('Conf/') => _Owner.policy,
    _ when key.startsWith(iconImageKeyPrefix) => _Owner.icons,
    _ => _Owner.servers,
  };
}

/// What is here wins, what is only in the file is taken.
const Set<BackupSection> _pictureSections = {
  BackupSection.servers,
  BackupSection.rules,
  BackupSection.apps,
  BackupSection.profiles,
  BackupSection.look,
};

/// The keys of the pictures worn by what [sections] of [entries] holds, whose
/// [policy] and [profiles] are read already. A picture nobody there wears is
/// not carried.
Set<String> _picturesWorn(
  Map<String, Object?> entries,
  Set<BackupSection> sections, {
  required TrafficPolicy policy,
  required SettingsProfiles profiles,
}) => {
  for (final digest in picturesAmong([
    if (sections.contains(BackupSection.servers)) ...[
      for (final server in readObjectList(entries, StorageKeys.serversList))
        ChosenIcon.parse(readString(server, serverIconKey)),
      for (final group in decodeServerCatalog(
        entries,
        StorageKeys.serversCatalog,
      ).groups)
        group.icon,
    ],
    if (sections.contains(BackupSection.rules))
      for (final group in policy.groups) group.icon,
    if (sections.contains(BackupSection.apps))
      for (final group in policy.appGroups) group.icon,
    if (sections.contains(BackupSection.profiles)) ...profiles.icons,
    if (sections.contains(BackupSection.look))
      ChosenIcon.parse(
        readString(
          readObject(
            readObject(entries, lookBackupKey),
            connectButtonPictureKey,
          ),
          'string',
        ),
      ),
  ]))
    '$iconImageKeyPrefix$digest',
};

Map<String, Object?> _keptOver(
  Map<String, Object?> here,
  Map<String, Object?> incoming,
) => <String, Object?>{...incoming, ...here};

/// Matched by stored id only: two records for one host may be two accesses,
/// and a dropped key cannot be rebuilt while a duplicate is one tap away. The
/// file's groups join ours, a server both place stays where it is here.
Map<String, Object?> _mergeServers(
  Map<String, Object?> here,
  Map<String, Object?> incoming,
) {
  final mine = readObjectList(here, StorageKeys.serversList);
  final known = {
    for (final entry in mine)
      if (readString(entry, storedServerIdKey) case final String id) id,
  };

  return <String, Object?>{
    ...(_keptOver(here, incoming)..remove(StorageKeys.ruleSetsOn)),
    StorageKeys.serversList: [
      ...mine,
      for (final entry in readObjectList(incoming, StorageKeys.serversList))
        if (!known.contains(readString(entry, storedServerIdKey))) entry,
    ],
    StorageKeys.defaultServerId:
        readString(here, StorageKeys.defaultServerId) ??
        readString(incoming, StorageKeys.defaultServerId),
    StorageKeys.serversCatalog: encodeServerCatalog(
      _mergedCatalog(
        decodeServerCatalog(here, StorageKeys.serversCatalog),
        decodeServerCatalog(incoming, StorageKeys.serversCatalog),
      ),
    ),
    // A side stored before the marks leaves them unknown, as it reads alone.
    if (here.containsKey(StorageKeys.ruleSetsOn) &&
        incoming.containsKey(StorageKeys.ruleSetsOn))
      StorageKeys.ruleSetsOn: {
        ...readStringList(here, StorageKeys.ruleSetsOn),
        ...readStringList(incoming, StorageKeys.ruleSetsOn),
      }.toList(),
  };
}

/// Unnormalized: the next load drops what names a server twice. A group both
/// hold gains the file's members laid out nowhere here, which would otherwise
/// land outside it and lose its subscription's rules.
ServerCatalog _mergedCatalog(ServerCatalog mine, ServerCatalog theirs) {
  final placed = mine.serverIds.toSet();
  final theirGroups = {for (final group in theirs.groups) group.id: group};
  final known = {for (final group in mine.groups) group.id};
  return ServerCatalog([
    for (final entry in mine.entries)
      if (entry case GroupEntry(:final group)
          when theirGroups.containsKey(group.id))
        GroupEntry(
          group.copyWith(
            serverIds: [
              ...group.serverIds,
              for (final id
                  in theirGroups[group.id]?.serverIds ?? const <String>[])
                if (!placed.contains(id)) id,
            ],
          ),
        )
      else
        entry,
    for (final entry in theirs.entries)
      if (entry is! GroupEntry || !known.contains(entry.group.id)) entry,
  ]);
}

/// Both lists of the document, each gaining what it lacks: a network by its
/// fingerprint, the server chosen for a network by the network.
Map<String, Object?> _mergeNetworks(
  Map<String, Object?> here,
  Map<String, Object?> incoming,
) {
  final mine = TrustedNetworksRepository.decode(here);
  final theirs = TrustedNetworksRepository.decode(incoming);
  return <String, Object?>{
    ..._keptOver(here, incoming),
    ...TrustedNetworksRepository.encode((
      trusted: mergedByKey(
        mine.trusted,
        theirs.trusted,
        (network) => network.fingerprint,
      ),
      servers: mergedByKey(
        mine.servers,
        theirs.servers,
        (rule) => (rule.transport, rule.fingerprint),
      ),
    )),
  };
}

/// Per subscription: what is here wins, a subscription only in the file is
/// taken along with it.
Map<String, Object?> _mergeProviderRules(
  Map<String, Object?> here,
  Map<String, Object?> incoming,
) => {
  ProviderRulesKeys.accepted: {
    ...readObject(incoming, ProviderRulesKeys.accepted),
    ...readObject(here, ProviderRulesKeys.accepted),
  },
};

enum _Owner {
  servers,
  policy,
  profiles,
  networks,
  icons,
  awgSets,
  xraySets,
  providerRules,
  tiles,
  look,
  lookFiles,
}
