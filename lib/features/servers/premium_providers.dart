import 'dart:async';
import 'dart:io';

import 'dart:ui';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/locale_resolution.dart';
import '../../l10n/app_localizations.dart';
import '../settings/settings_providers.dart';

import '../../core/errors.dart';
import '../../core/file_paths.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../data/premium/gateway_identity.dart';
import '../../data/premium/gateway_mirrors.dart';
import '../../data/premium/gateway_transport.dart';
import '../../data/premium/premium_gateway.dart';
import '../../data/premium/premium_installation.dart';
import '../../data/premium/premium_keys.dart';
import '../../data/storage/platform_storage.dart';
import '../../data/storage/storage_providers.dart';
import '../../domain/server/premium_account.dart';
import '../../domain/server/premium_servers.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_catalog.dart';
import '../../domain/server/subscription.dart';
import 'servers_providers.dart';
import 'server_removal_providers.dart';

part 'premium_providers.g.dart';

const AppLogger _logger = AppLogger('premium');

/// The gateway's own window for "ends soon", reported with a renewal.
const Duration _gatewayEndsSoon = Duration(days: 30);

/// An access this close to its end is issued anew before a connection.
const Duration _accessMargin = Duration(minutes: 10);

/// The lifetime assumed for an access whose end the gateway does not name.
const Duration _accessLasts = Duration(hours: 2);

/// The application's language, which the gateway names its places in.
Locale _appLocale(Ref ref) =>
    appLocaleOf(ref.read(languageControllerProvider).languageCode);

/// A seam, so tests meet a gateway in memory.
@Riverpod(keepAlive: true)
PremiumGateway premiumGateway(Ref ref) {
  final identity = GatewayIdentity.built;
  return PremiumGateway(
    IoGatewayTransport(
      identity: identity,
      mirrors: identity == null
          ? null
          : StoredGatewayMirrors(
              () => ref.read(gatewayMirrorsStoreProvider.future),
              identity: identity,
            ),
    ),
    language: () => _appLocale(ref).languageCode,
  );
}

/// A seam, so a widget test can offer Premium in a build without the key.
@Riverpod(keepAlive: true)
bool premiumOffered(Ref ref) => GatewayIdentity.built != null;

Duration? _noRetry(int retryCount, Object error) => null;

/// Not retried: a request waits on it, and [PremiumController] reads the file
/// again on its next attempt.
@Riverpod(keepAlive: true, retry: _noRetry)
Future<String> premiumInstallation(Ref ref) async => readPremiumInstallation(
  File(
    pathIn(
      (await platformSupportDirectory()).path,
      premiumInstallationFileName,
    ),
  ),
);

@Riverpod(keepAlive: true)
Future<PremiumKeys> premiumKeys(Ref ref) async =>
    PremiumKeys(await ref.watch(premiumStoreProvider.future));

/// Whom each country's file of [groupId] was handed to, by country.
@riverpod
Future<Map<String, PremiumFileLabel>> premiumFileLabels(
  Ref ref,
  String groupId,
) async {
  final keys = await ref.watch(premiumKeysProvider.future);
  return switch (await keys.labels(groupId)) {
    Success(:final value) => value,
    Failure(:final failure) => throw failure,
  };
}

/// The ids of the Premium groups something is being done to right now. One
/// change at a time per group, as an issue spends a device slot. A read runs
/// beside it, since it touches only the account.
@Riverpod(keepAlive: true)
class PremiumController extends _$PremiumController {
  @override
  Set<String> build() => const {};

  final Map<String, Completer<void>> _changing = {};
  final Map<String, Future<Result<void>>> _reading = {};
  final Set<String> _renewing = {};

  /// Groups whose account an issue or a deferred launch read left behind,
  /// read once a tunnel is up and the gateway is likelier to answer.
  final Set<String> _stale = {};

  /// Issues the catalog did not take. The gateway revoked the access each
  /// replaced, so a connection writes this one down before anything else.
  /// Kept beside the key too, so a restart does not lose it.
  final Map<String, UnwrittenIssue> _unwritten = {};

  /// Those a run before this one left in the premium document, read once
  /// before anything else touches them.
  Future<void>? _recalling;
  bool _recalled = false;

  /// Bumped as a group takes another key: an answer to the key before it is
  /// not the account's any more.
  final Map<String, int> _keyRevisions = {};

  /// Named here, in the application's language, at each reading.
  String get _allowlistName =>
      lookupAppLocalizations(_appLocale(ref)).serverShelfAllowlist;

  /// Returns the new group's id. The key is kept only once the gateway took
  /// it. A country gets its config when it is connected.
  Future<Result<String>> connect(String key, {required String name}) async {
    final PremiumAccount account;
    switch (await _gateway(
      (gateway, installation) => gateway.account(key, installation),
    )) {
      case Failure(:final failure):
        return Result.failure(failure);
      case Success(:final value):
        account = value;
    }
    final group = ServerGroup(
      id: newGroupId(),
      name: account.plan ?? name,
      source: PremiumSource(account: account, updatedAt: DateTime.now()),
    );
    final keys = await ref.read(premiumKeysProvider.future);
    if (await keys.write(group.id, key) case Failure(:final failure)) {
      return Result.failure(failure);
    }
    final settled = await ref
        .read(serversControllerProvider.notifier)
        .settleSubscription(
          group,
          premiumServers(
            groupId: group.id,
            countries: account.countries,
            current: const [],
            allowlistName: _allowlistName,
          ),
        );
    return switch (settled) {
      Failure(:final failure) => Result.failure(failure),
      Success() => Result.success(group.id),
    };
  }

  /// Reads the account again, a failure is kept on the group. An expired
  /// access waits for the next connection, since a new issue cuts a session
  /// running on the old one. A second ask while one reads joins it.
  Future<Result<void>> refresh(String groupId) {
    if (_reading[groupId] case final running?) return running;
    _stale.remove(groupId);
    final read = _readAccount(groupId).whenComplete(() {
      _reading.remove(groupId);
      _publish();
    });
    _reading[groupId] = read;
    _publish();
    return read;
  }

  /// Every group whose interval has run out, one at a time. At [launch] also
  /// those read at every start. A build without the gateway's key reads none.
  /// With auto-connect on, the launch read waits for the tunnel.
  Future<void> refreshDue({DateTime? now, bool launch = false}) async {
    if (!ref.read(premiumOfferedProvider)) return;
    final begun = now ?? DateTime.now();
    final deferred = launch && ref.read(autoConnectControllerProvider);
    await _refreshWhere((id, source) {
      if (source.dueAt(now ?? DateTime.now())) return true;
      if (!launch ||
          !source.refreshesOnLaunch ||
          (source.updatedAt?.isAfter(begun) ?? false)) {
        return false;
      }
      if (deferred) _stale.add(id);
      return !deferred;
    });
  }

  /// Each is asked about right before its turn: those before it take time, and
  /// a read by hand meanwhile may have made its own needless.
  Future<void> _refreshWhere(
    bool Function(String groupId, PremiumSource source) wanted,
  ) async {
    final snapshot = await ref.read(serversControllerProvider.future);
    for (final id in [for (final group in snapshot.catalog.groups) group.id]) {
      final source = await _source(id);
      if (source != null && wanted(id, source)) await refresh(id);
    }
  }

  /// Once a tunnel is up: a gateway out of reach on this network may answer
  /// through it, and an account left behind is read through it.
  Future<void> retryFailed() async {
    if (!ref.read(premiumOfferedProvider)) return;
    await _refreshWhere(
      (id, source) => _stale.contains(id) || source.failure != null,
    );
  }

  Future<Result<void>> setInterval(
    String groupId,
    SubscriptionInterval interval,
  ) => _update(groupId, (source) => source.copyWith(interval: interval));

  Future<Result<void>> setRefreshesOnLaunch(
    String groupId, {
    required bool refreshes,
  }) => _update(
    groupId,
    (source) => source.copyWith(refreshesOnLaunch: refreshes),
  );

  /// Takes effect at the next connection, which issues the config anew.
  Future<Result<void>> setProtocol(String groupId, PremiumProtocol protocol) =>
      _update(groupId, (source) => source.copyWith(protocol: protocol));

  /// Before a tunnel is raised on [serverId]: a country of a Premium group
  /// gets its config when it holds none, holds another protocol's, or its
  /// access is about to run out. The country that held the place is left without.
  Future<Result<void>> prepare(String serverId) async {
    await _recall();
    for (;;) {
      final servers = await ref.read(serversControllerProvider.future);
      if (servers.catalog.groupOf(serverId)?.id case final groupId?
          when _unwritten.containsKey(groupId)) {
        if (_changing[groupId] case final running?) {
          await running.future;
          continue;
        }
        final written = await _change(groupId, () => _writeIssued(groupId));
        if (written case Failure(:final failure)) {
          return Result.failure(failure);
        }
        continue;
      }
      final plan = _issueFor(servers, serverId);
      if (plan == null) return const Result.success(null);
      if (_changing[plan.groupId] case final running?) {
        await running.future;
        continue;
      }
      return _change(plan.groupId, () => _issue(plan));
    }
  }

  /// Whether [prepare] would go to the gateway, read from what is held.
  /// Any Premium country may hold an unwritten issue until those are read.
  bool needsIssue(String serverId) => switch (ref
      .read(serversControllerProvider)
      .value) {
    final ServersState servers => switch (servers.catalog.groupOf(serverId)) {
      final group? when !_recalled && group.source is PremiumSource => true,
      final group =>
        _unwritten.containsKey(group?.id) ||
            _issueFor(servers, serverId) != null,
    },
    null => false,
  };

  Future<void> _recall() => _recalling ??= _readUnwritten();

  Future<void> _readUnwritten() async {
    final keys = await ref.read(premiumKeysProvider.future);
    switch (await keys.unwritten()) {
      case Failure(:final failure):
        _logger.failure('Unwritten issues were not read', failure);
        _recalling = null;
      case Success(:final value):
        for (final MapEntry(:key, :value) in value.entries) {
          _unwritten.putIfAbsent(key, () => value);
        }
        _recalled = true;
    }
  }

  _IssuePlan? _issueFor(ServersState servers, String serverId) {
    final group = servers.catalog.groupOf(serverId);
    final source = switch (group?.source) {
      final PremiumSource source => source,
      _ => null,
    };
    final country = group == null ? null : premiumCountryOf(group.id, serverId);
    if (group == null || source == null || country == null) return null;
    final offered =
        source.account?.countryWithCode(country)?.issuable ??
        PremiumProtocol.values;
    final protocol = offered.contains(source.protocol)
        ? source.protocol
        : offered.firstOrNull ?? source.protocol;
    final now = DateTime.now();
    final held = source.country == country
        ? servers.servers.withId(serverId)?.defaultContainerName
        : null;
    if (held == protocol.container &&
        !source.accessExpiredAt(now.add(_accessMargin))) {
      return null;
    }
    return _IssuePlan(
      groupId: group.id,
      country: country,
      protocol: protocol,
      holdsPlace: source.country != null,
      holdsUsable: held != null && !source.accessExpiredAt(now),
    );
  }

  Future<Result<void>> _issue(_IssuePlan plan) async {
    final String key;
    switch (await _key(plan.groupId)) {
      case Failure(:final failure):
        return Result.failure(failure);
      case Success(:final value):
        key = value;
    }
    _logger.info('Issuing ${plan.protocol.wire}');
    final PremiumIssued issued;
    switch (await _gateway(
      (gateway, installation) => gateway.issue(
        key,
        installation,
        country: plan.country,
        protocol: plan.protocol,
        again: plan.holdsPlace,
        connecting: true,
      ),
    )) {
      case Failure(:final failure):
        _logger.failure('Issue failed', failure);
        if (plan.holdsUsable && _outOfReach(failure)) {
          _logger.info('Connecting on the config held');
          return const Result.success(null);
        }
        return Result.failure(failure);
      case Success(:final value):
        issued = value;
    }

    final pending = _unwritten[plan.groupId] = UnwrittenIssue(
      country: plan.country,
      protocol: plan.protocol,
      issued: issued,
      issuedAt: DateTime.now(),
    );
    _logger.info('Issued ${plan.protocol.wire}');
    // Kept before the catalog is written, so a refusal there loses nothing.
    final keys = await ref.read(premiumKeysProvider.future);
    if (await keys.keepUnwritten(plan.groupId, pending) case Failure(
      :final failure,
    )) {
      _logger.failure('The issued config was not kept aside', failure);
    }
    return _writeIssued(plan.groupId, pending);
  }

  Future<Result<void>> _writeIssued(
    String groupId, [
    UnwrittenIssue? pending,
  ]) async {
    final unwritten = pending ?? _unwritten[groupId];
    if (unwritten == null) return const Result.success(null);
    final UnwrittenIssue(:country, :protocol, :issued, :issuedAt) = unwritten;
    final settled = await _settle(
      groupId,
      (source) => source.copyWith(
        country: country,
        protocol: protocol,
        accessExpiresAt: issued.accessExpiresAt ?? issuedAt.add(_accessLasts),
        issuedAt: issuedAt,
        clearFailure: true,
      ),
      issued: issued.server,
    );
    if (settled case Failure(:final failure)) {
      _logger.failure('The issued config was not written down', failure);
      return Result.failure(failure);
    }
    if (identical(_unwritten[groupId], unwritten)) {
      _unwritten.remove(groupId);
      await _forgetUnwritten(groupId);
    }
    _stale.add(groupId);
    return const Result.success(null);
  }

  /// A record left behind is written again at the next start.
  Future<void> _forgetUnwritten(String groupId) async {
    final keys = await ref.read(premiumKeysProvider.future);
    if (await keys.forgetUnwritten(groupId) case Failure(:final failure)) {
      _logger.failure('A kept issue was not dropped', failure);
    }
  }

  /// Taken only once the gateway let it in. The config held stays only when
  /// the new key's account lists it as this device's.
  Future<Result<void>> replaceKey(String groupId, String key) =>
      _change(groupId, () async {
        await _recall();
        final PremiumAccount account;
        switch (await _gateway(
          (gateway, installation) => gateway.account(key, installation),
        )) {
          case Failure(:final failure):
            return Result.failure(failure);
          case Success(:final value):
            account = value;
        }
        final String installation;
        switch (await _installation()) {
          case Failure(:final failure):
            return Result.failure(failure);
          case Success(:final value):
            installation = value;
        }
        _keyRevisions[groupId] = _keyRevision(groupId) + 1;
        final keys = await ref.read(premiumKeysProvider.future);
        if (await keys.write(groupId, key) case Failure(:final failure)) {
          return Result.failure(failure);
        }
        _unwritten.remove(groupId);
        return _settle(groupId, (source) {
          final held = account.issued.any(
            (issue) =>
                issue.isDevice &&
                issue.installation == installation &&
                issue.code == source.country,
          );
          return source.copyWith(
            account: account,
            updatedAt: DateTime.now(),
            clearFailure: true,
            clearIssue: !held,
          );
        });
      });

  /// Another installation loses its access at once and may ask again. This
  /// one also loses its server.
  Future<Result<void>> revokeDevice(String groupId, PremiumIssue device) =>
      _change(groupId, () async {
        final bool own;
        switch (await _installation()) {
          case Failure(:final failure):
            return Result.failure(failure);
          case Success(:final value):
            own = device.installation == value;
        }
        final revoked = own
            ? await _revokeOwn(groupId, device.code)
            : await _revoke(groupId, device.code, device: device.installation);
        if (revoked case Failure(:final failure)) {
          return Result.failure(failure);
        }
        await _readAccount(groupId);
        return const Result.success(null);
      });

  /// With [revoke] the device slot goes back to the subscription first. A
  /// revoke that failed leaves the server where it was.
  Future<Result<void>> removeServer(String groupId, {required bool revoke}) =>
      _change(groupId, () async {
        final source = await _source(groupId);
        final country = source?.country;
        if (source == null) return const Result.success(null);
        if (revoke && country != null) {
          return _revokeOwn(groupId, country);
        }
        return _dropDevice(groupId);
      });

  Future<Result<void>> removeGroup(String groupId, {required bool revoke}) =>
      _change(groupId, () async {
        await _recall();
        final source = await _source(groupId);
        if (source == null) return const Result.success(null);
        if (source.country case final country? when revoke) {
          if (await _revoke(groupId, country) case Failure(:final failure)) {
            return Result.failure(failure);
          }
        }
        final deleted = await ref
            .read(serverRemovalProvider.notifier)
            .deleteGroup(groupId, withServers: true);
        if (deleted case Failure(:final failure)) {
          return Result.failure(failure);
        }
        _unwritten.remove(groupId);
        final keys = await ref.read(premiumKeysProvider.future);
        final forgotten = await keys.forget(groupId);
        ref.invalidate(premiumFileLabelsProvider(groupId));
        return forgotten;
      });

  /// A country's AmneziaWG file for a router or another person. The text is
  /// not kept, the caller hands it over, while [label] stays as the file's.
  /// Takes a slot of its own and revokes the country's earlier file.
  Future<Result<String?>> routerFile(
    String groupId,
    String country, {
    PremiumFileLabel? label,
  }) async {
    final file = await _change(groupId, () async {
      final String key;
      switch (await _key(groupId)) {
        case Failure(:final failure):
          return Result<String?>.failure(failure);
        case Success(:final value):
          key = value;
      }
      final file = await _gateway(
        (gateway, installation) =>
            gateway.routerFile(key, installation, country: country),
      );
      if (file is Success<String>) await _label(groupId, country, label);
      return file;
    });
    if (file case Success(value: _?)) unawaited(refresh(groupId));
    return file;
  }

  /// Null takes the label off. The file itself is not touched.
  Future<Result<void>> setFileLabel(
    String groupId,
    String country,
    PremiumFileLabel? label,
  ) async {
    final keys = await ref.read(premiumKeysProvider.future);
    final written = await keys.writeLabel(groupId, country, label);
    ref.invalidate(premiumFileLabelsProvider(groupId));
    return written;
  }

  /// The file is already out, so a label that was not written does not undo
  /// it.
  Future<void> _label(
    String groupId,
    String country,
    PremiumFileLabel? label,
  ) async {
    if (await setFileLabel(groupId, country, label) case Failure(
      :final failure,
    )) {
      _logger.failure('The file label was not written', failure);
    }
  }

  Future<Result<void>> revokeRouterFile(String groupId, String country) =>
      _change(groupId, () async {
        final revoked = switch (await _key(groupId)) {
          Success(:final value) => await _gateway(
            (gateway, installation) =>
                gateway.revokeRouterFile(value, installation, country: country),
          ),
          Failure(:final failure) => Result<void>.failure(failure),
        };
        if (revoked case Failure(:final failure)) {
          return Result.failure(failure);
        }
        await _label(groupId, country, null);
        await _readAccount(groupId);
        return const Result.success(null);
      });

  /// The gateway's renewal page, told how the subscription stands. Null to a
  /// second ask while the first is out, so one page opens.
  Future<Result<Uri?>> renewalLink(String groupId) async {
    if (!_renewing.add(groupId)) return const Result.success(null);
    _publish();
    try {
      return await _renewal(groupId);
    } finally {
      _renewing.remove(groupId);
      _publish();
    }
  }

  Future<Result<Uri>> _renewal(String groupId) async {
    final source = await _source(groupId);
    final String key;
    switch (await _key(groupId)) {
      case Failure(:final failure):
        return Result.failure(failure);
      case Success(:final value):
        key = value;
    }
    final now = DateTime.now();
    final standing = switch (source?.account?.endsAt) {
      final ends? when !ends.isAfter(now) => PremiumStanding.ended,
      final ends? when ends.difference(now) <= _gatewayEndsSoon =>
        PremiumStanding.endsSoon,
      _ => PremiumStanding.active,
    };
    return _gateway(
      (gateway, installation) =>
          gateway.renewalLink(key, installation, standing),
    );
  }

  Future<Result<void>> _revokeOwn(String groupId, String country) async {
    if (await _revoke(groupId, country) case Failure(:final failure)) {
      return Result.failure(failure);
    }
    return _dropDevice(groupId);
  }

  Future<Result<void>> _dropDevice(String groupId) async {
    await _recall();
    _unwritten.remove(groupId);
    await _forgetUnwritten(groupId);
    return _settle(groupId, (source) => source.copyWith(clearIssue: true));
  }

  /// The source changed by [change] and the servers laid out anew from its
  /// account. [issued] is the config just got for its country. Nothing changes
  /// once the group took a key after [keyRevision].
  Future<Result<void>> _settle(
    String groupId,
    PremiumSource Function(PremiumSource source) change, {
    Server? issued,
    int? keyRevision,
  }) {
    final allowlistName = _allowlistName;
    return ref.read(serversControllerProvider.notifier).change((stored) {
      if (keyRevision != null && keyRevision != _keyRevision(groupId)) {
        return stored;
      }
      var snapshot = stored;
      var group = snapshot.catalog.groupWithId(groupId);
      if (group?.source case PremiumSource(country: null)) {
        // Servers filled through the web portal are country files, not this device: they leave as ordinary servers.
        for (final id in group?.serverIds ?? const <String>[]) {
          if (premiumCountryOf(groupId, id) == null) {
            snapshot = snapshot.withCatalog(
              snapshot.catalog.withServerOutOfGroup(id),
            );
          }
        }
        group = snapshot.catalog.groupWithId(groupId);
      }
      final source = switch (group?.source) {
        final PremiumSource source => source,
        _ => null,
      };
      if (group == null || source == null) return snapshot;
      final next = change(source);
      return snapshot.settled(
        group.copyWith(source: next),
        premiumServers(
          groupId: groupId,
          countries: next.account?.countries ?? const [],
          current: snapshot.servers.withIds(group.serverIds),
          allowlistName: allowlistName,
          issuedCountry: next.country,
          issued: issued,
        ),
      );
    });
  }

  int _keyRevision(String groupId) => _keyRevisions[groupId] ?? 0;

  Future<Result<void>> _revoke(
    String groupId,
    String country, {
    String? device,
  }) async => switch (await _key(groupId)) {
    Success(:final value) => await _gateway(
      (gateway, installation) =>
          gateway.revoke(value, installation, country: country, device: device),
    ),
    Failure(:final failure) => Result.failure(failure),
  };

  /// Failing to read is kept on the group, not thrown, and so is failing to
  /// write down what was read. An answer to a key since replaced is dropped.
  Future<Result<void>> _readAccount(String groupId) async {
    final revision = _keyRevision(groupId);
    final result = switch (await _key(groupId)) {
      Success(:final value) => await _gateway(
        (gateway, installation) => gateway.account(value, installation),
      ),
      Failure(:final failure) => Result<PremiumAccount>.failure(failure),
    };
    // The same failure again would republish the whole catalog for nothing.
    if (result case Failure(:final failure)
        when (await _source(groupId))?.failure == _reasonOf(failure)) {
      return Result.failure(failure);
    }
    final settled = await _settle(
      groupId,
      (source) => switch (result) {
        Success(:final value) => source.copyWith(
          account: value,
          updatedAt: DateTime.now(),
          clearFailure: true,
        ),
        Failure(:final failure) => source.copyWith(failure: _reasonOf(failure)),
      },
      keyRevision: revision,
    );
    if (revision != _keyRevision(groupId)) return const Result.success(null);
    return switch ((result, settled)) {
      (Failure(:final failure), _) ||
      (_, Failure(:final failure)) => Result.failure(failure),
      _ => const Result.success(null),
    };
  }

  Future<Result<T>> _gateway<T>(
    Future<Result<T>> Function(PremiumGateway gateway, String installation) act,
  ) async {
    if (!ref.read(premiumOfferedProvider)) {
      return const Result.failure(
        PremiumFailure(PremiumFailureReason.notOffered),
      );
    }
    return switch (await _installation()) {
      Failure(:final failure) => Result.failure(failure),
      Success(:final value) => act(ref.read(premiumGatewayProvider), value),
    };
  }

  Future<Result<String>> _installation() async {
    try {
      return Result.success(await ref.read(premiumInstallationProvider.future));
    } on AppFailure catch (failure) {
      ref.invalidate(premiumInstallationProvider);
      return Result.failure(failure);
    }
  }

  Future<Result<String>> _key(String groupId) async {
    final keys = await ref.read(premiumKeysProvider.future);
    return switch (await keys.read(groupId)) {
      Success(value: final key?) => Result.success(key),
      Success() => const Result.failure(
        PremiumFailure(PremiumFailureReason.noKey),
      ),
      Failure(:final failure) => Result.failure(failure),
    };
  }

  Future<PremiumSource?> _source(String groupId) async {
    final snapshot = await ref.read(serversControllerProvider.future);
    return switch (snapshot.catalog.groupWithId(groupId)?.source) {
      final PremiumSource source => source,
      _ => null,
    };
  }

  Future<Result<void>> _update(
    String groupId,
    PremiumSource Function(PremiumSource) change,
  ) => ref
      .read(serversControllerProvider.notifier)
      .updateGroup(
        groupId,
        (group) => switch (group.source) {
          final PremiumSource source => group.copyWith(source: change(source)),
          _ => group,
        },
      );

  /// A second ask while one runs changes nothing: an issue spends a slot.
  /// Claimed before the first await, so two asks in one turn see each other.
  Future<Result<T?>> _change<T>(
    String groupId,
    Future<Result<T?>> Function() act,
  ) async {
    if (_changing.containsKey(groupId)) {
      _logger.info('Asked again while busy; nothing done');
      return const Result.success(null);
    }
    _changing[groupId] = Completer<void>();
    _publish();
    try {
      return await act();
    } finally {
      _changing.remove(groupId)?.complete();
      _publish();
    }
  }

  void _publish() =>
      state = {..._changing.keys, ..._reading.keys, ..._renewing};
}

final class _IssuePlan {
  const _IssuePlan({
    required this.groupId,
    required this.country,
    required this.protocol,
    required this.holdsPlace,
    required this.holdsUsable,
  });

  final String groupId;
  final String country;
  final PremiumProtocol protocol;

  /// This installation has its device place already: issuing again takes no
  /// second one, so an issue lost on the way may be asked once more.
  final bool holdsPlace;

  /// The country holds a config whose access still runs, which a connection
  /// falls back on when the gateway cannot be reached.
  final bool holdsUsable;
}

/// Not the gateway's word on the key or the subscription: the config held is
/// as good as before.
bool _outOfReach(AppFailure failure) => switch (_reasonOf(failure)) {
  PremiumFailureReason.unreached ||
  PremiumFailureReason.unavailable ||
  PremiumFailureReason.rateLimited => true,
  _ => false,
};

PremiumFailureReason _reasonOf(AppFailure failure) => switch (failure) {
  PremiumFailure(:final reason) => reason,
  _ => PremiumFailureReason.unavailable,
};
