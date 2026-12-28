import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/version.dart';
import '../../core/errors.dart';
import '../../core/https_url.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../data/backup/local_copies.dart';
import '../../data/net/https_fetch.dart';
import '../../data/platform/system_name.dart';
import '../../data/platform/system_release.dart';
import '../../data/storage/servers_repository.dart';
import '../../data/storage/storage_providers.dart';
import '../../data/subscription/device_identity.dart';
import '../../data/subscription/provider_rules_codec.dart';
import '../../data/subscription/subscription_body.dart';
import '../../data/subscription/subscription_merge.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_catalog.dart';
import '../../domain/server/subscription.dart';
import '../../domain/server/subscription_view.dart';
import '../home/connection_providers.dart';
import 'premium_providers.dart';
import 'provider_rules_providers.dart';
import 'servers_providers.dart';

part 'subscription_providers.g.dart';

const AppLogger _logger = AppLogger('subscription');

/// A list of a few hundred servers is a few hundred kilobytes.
const int _subscriptionMaxBytes = 8 * 1024 * 1024;

/// One address alone gets the whole of today's bound. With a fallback the
/// two share it, the fallback the larger part as the last chance.
const Duration _aloneLimit = Duration(seconds: 30);
const Duration _beforeFallbackLimit = Duration(seconds: 10);
const Duration _fallbackLimit = Duration(seconds: 20);

DateTime? _askAfter(Map<String, String> headers) {
  final now = DateTime.now();
  final asked = retryAfterOf(headers, now);
  if (asked == null) return null;
  final latest = now.add(SubscriptionSource.longestHoldOff);
  return asked.isAfter(latest) ? latest : asked;
}

/// [headers] carry the device id where allowed and an agent chosen for the
/// subscription. Names are lowercase, so they replace the defaults.
/// [hostHeaders] do not follow a redirect to another host.
typedef SubscriptionFetch = Future<HttpsAnswer> Function(
  Uri url,
  Map<String, String> headers, {
  required Duration limit,
  Map<String, String> hostHeaders,
});

/// A seam, so tests need no network. The application names itself unless the
/// subscription names another agent: a panel picks the format of its answer
/// by the agent.
@Riverpod(keepAlive: true)
SubscriptionFetch subscriptionFetch(Ref ref) =>
    (url, headers, {required limit, hostHeaders = const {}}) => fetchHttps(
      url,
      what: 'A subscription',
      maxBytes: _subscriptionMaxBytes,
      limit: limit,
      via: ref.read(ownFetchProxyProvider),
      headers: {
        'user-agent': 'Verqis/$appVersion',
        'accept': '*/*',
        ...headers,
      },
      hostHeaders: hostHeaders,
    );

/// Read only for a subscription allowed to send it.
@Riverpod(keepAlive: true)
Future<Result<DeviceIdentity>> deviceIdentity(Ref ref) async {
  final store = await ref.watch(deviceStoreProvider.future);
  return switch (await loadDeviceSecret(store)) {
    Failure(:final failure) => Result.failure(failure),
    Success(:final value) => Result.success(
      DeviceIdentity(
        secret: value,
        system: systemFamily(),
        release: await systemRelease(),
      ),
    ),
  };
}

/// The ids of the subscriptions being fetched right now.
@Riverpod(keepAlive: true)
class SubscriptionsController extends _$SubscriptionsController {
  final Map<String, Future<Result<SubscriptionChanges?>>> _refreshing = {};

  @override
  Set<String> build() => const {};

  /// Returns the new group's id. [name] stands in until the provider gives
  /// its title.
  Future<Result<String>> add(
    String address, {
    String? name,
    bool sendsDeviceId = false,
    List<String> serverResolvers = const [],
  }) async {
    final url = httpsUrl(address);
    if (url == null) {
      return const Result.failure(
        SubscriptionFailure(SubscriptionFailureReason.notHttps),
      );
    }
    final current = await ref.read(serversControllerProvider.future);
    final known = current.catalog.groups.any(
      (group) => group.subscription?.url == url.toString(),
    );
    if (known) {
      return const Result.failure(
        SubscriptionFailure(SubscriptionFailureReason.duplicate),
      );
    }

    final source = SubscriptionSource(
      url: url.toString(),
      sendsDeviceId: sendsDeviceId,
      serverResolvers: serverResolvers,
    );
    final _Fetched fetched;
    switch (await _fetch(url, source, tag: null)) {
      case Failure(:final failure):
        return Result.failure(failure);
      case Success(value: final _Fetched value):
        fetched = value;
      // A 304 answers a tag, and the first fetch sends none.
      case Success(value: _Unchanged()):
        return const Result.failure(
          SubscriptionFailure(SubscriptionFailureReason.refused),
        );
    }
    final parsed = fetched.parsed;
    final merge = mergeSubscription(
      current: const [],
      nodes: const {},
      fresh: parsed.servers,
      newId: newServerId,
    );
    final group = ServerGroup(
      id: newGroupId(),
      name: parsed.meta.title ?? name ?? url.host,
      source: _arrived(source, fetched, merge, first: true),
    );
    final settled = await ref
        .read(serversControllerProvider.notifier)
        .settleSubscription(group, merge.servers);
    if (settled case Failure(:final failure)) return Result.failure(failure);
    await _offerRules(group.id, parsed.meta, automatic: false);
    return Result.success(group.id);
  }

  /// A failure is kept on the subscription and its servers stay as they were.
  /// A second ask while one runs waits for nothing, changes nothing and
  /// succeeds with null. [automatic] is an update nobody asked for.
  Future<Result<SubscriptionChanges?>> refresh(
    String groupId, {
    bool automatic = false,
  }) async {
    if (state.contains(groupId)) return const Result.success(null);
    state = {...state, groupId};
    final refreshing = _refresh(groupId, automatic: automatic);
    _refreshing[groupId] = refreshing;
    try {
      return await refreshing;
    } finally {
      _refreshing.removeWhere((id, _) => id == groupId);
      state = {...state}..remove(groupId);
    }
  }

  /// The update already running answers instead of a second one, for a caller
  /// that needs to know what changed. Nobody asked for it.
  Future<Result<SubscriptionChanges?>> refreshJoining(String groupId) =>
      _refreshing[groupId] ?? refresh(groupId, automatic: true);

  /// [address] is a replacement tried in place of the stored source, which a
  /// failure leaves as it was. The answer is laid onto the group as stored,
  /// a group removed or repointed meanwhile is left alone and yields null.
  Future<Result<SubscriptionChanges?>> _refresh(
    String groupId, {
    SubscriptionSource? address,
    bool automatic = false,
  }) async {
    final servers = ref.read(serversControllerProvider.notifier);
    final group = (await ref.read(serversControllerProvider.future)).catalog
        .groupWithId(groupId);
    final asked = group?.subscription;
    final source = asked == null ? null : address ?? asked;
    if (group == null || asked == null || source == null) {
      return const Result.success(null);
    }
    final url = httpsUrl(source.url);
    if (url == null) {
      return const Result.failure(
        SubscriptionFailure(SubscriptionFailureReason.notHttps),
      );
    }

    // A group emptied here would stay empty on a 304: nothing to stand.
    final tag = group.serverIds.isEmpty ? null : asked.arrival.entityTag;
    switch (await _fetch(url, source, tag: tag)) {
      case Failure(:final failure):
        if (failure case final SubscriptionFailure failure
            when address == null) {
          await servers.updateGroup(
            groupId,
            (group) => group.subscription?.url == asked.url
                ? group.copyWith(
                    source: group.subscription?.failedAt(
                      failure,
                      DateTime.now(),
                    ),
                  )
                : group,
          );
        }
        return Result.failure(failure);
      case Success(value: final _Fetched value):
        return _settle(
          group,
          value,
          askedUrl: asked.url,
          replacement: address?.url,
          automatic: automatic,
        );
      case Success(value: final _Unchanged value):
        return _stand(groupId, value, askedUrl: asked.url);
    }
  }

  /// The servers held stand, the group is only told when it was asked.
  Future<Result<SubscriptionChanges?>> _stand(
    String groupId,
    _Unchanged unchanged, {
    required String askedUrl,
  }) async {
    final now = DateTime.now();
    final usage = usageOfHeaders(unchanged.headers);
    final stood = await ref
        .read(serversControllerProvider.notifier)
        .updateGroup(groupId, (group) {
          final held = group.subscription;
          if (held == null || held.url != askedUrl) return group;
          return group.copyWith(
            source: held.copyWith(
              clearFailure: true,
              arrival: held.arrival.stoodAt(
                now,
                usage: usage,
                fromFallback: unchanged.fromFallback,
              ),
            ),
          );
        });
    if (stood case Failure(:final failure)) return Result.failure(failure);
    return const Result.success(SubscriptionChanges());
  }

  Future<Result<SubscriptionChanges?>> _settle(
    ServerGroup group,
    _Fetched fetched, {
    required String askedUrl,
    required String? replacement,
    required bool automatic,
  }) async {
    final groupId = group.id;
    final servers = ref.read(serversControllerProvider.notifier);
    final live =
        ref.read(connectionStateControllerProvider) !=
        ConnectionStatus.disconnected;
    ({ServersSnapshot laid, SubscriptionMerge merge})? layOnto(
      ServersSnapshot stored,
    ) => _laidOnto(
      stored,
      groupId,
      fetched,
      askedUrl: askedUrl,
      replacement: replacement,
      live: live,
    );

    // Judged on what is shown, the copy is a safety net taken before the write.
    final shown = layOnto(
      (await ref.read(serversControllerProvider.future)).snapshot,
    );
    if (shown != null && shown.merge.changes.lost > 0) {
      await (await ref.read(backupRepositoryProvider.future))
          .keepCopy(LocalCopyReason.subscriptionTrimmed, subject: group.name);
      ref.invalidate(localCopiesProvider);
    }
    SubscriptionMerge? merged;
    final settled = await servers.change((stored) {
      final laid = layOnto(stored);
      if (laid == null) return stored;
      merged = laid.merge;
      return laid.laid;
    });
    if (settled case Failure(:final failure)) return Result.failure(failure);
    final merge = merged;
    if (merge == null) return const Result.success(null);
    await _offerRules(groupId, fetched.parsed.meta, automatic: automatic);
    return Result.success(merge.changes);
  }

  /// Null once the group is gone or no longer follows [askedUrl].
  ({ServersSnapshot laid, SubscriptionMerge merge})? _laidOnto(
    ServersSnapshot stored,
    String groupId,
    _Fetched fetched, {
    required String askedUrl,
    required String? replacement,
    required bool live,
  }) {
    final group = stored.catalog.groupWithId(groupId);
    final held = group?.subscription;
    if (group == null || held == null || held.url != askedUrl) return null;
    final source = replacement == null
        ? held
        : held.copyWith(url: replacement, clearFailure: true);
    final parsed = fetched.parsed;
    final active = stored.activeServer?.id;
    final merge = mergeSubscription(
      current: stored.servers.withIds(group.serverIds),
      nodes: source.arrival.nodes,
      fresh: parsed.servers,
      newId: newServerId,
      keep: live && group.serverIds.contains(active) ? active : null,
    );
    final title = parsed.meta.title;
    return (
      laid: stored.settled(
        group.copyWith(
          name: source.followsTitle && title != null ? title : null,
          source: _arrived(source, fetched, merge, first: false),
        ),
        merge.servers,
      ),
      merge: merge,
    );
  }

  /// Not reaching the set keeps what is held and never fails the subscription.
  /// The device id goes only to the subscription's own host, on any port, and
  /// by the switch as it stands now.
  Future<void> _offerRules(
    String groupId,
    SubscriptionMeta meta, {
    required bool automatic,
  }) async {
    final ProviderRulesRead read;
    if (httpsUrl(meta.rulesUrl ?? '') case final Uri url) {
      final source = (await ref.read(serversControllerProvider.future)).catalog
          .groupWithId(groupId)
          ?.subscription;
      if (source == null) return;
      var device = const <String, String>{};
      if (Uri.parse(source.url).host == url.host) {
        switch (await _deviceHeaders(url, source)) {
          case Failure(:final failure):
            _logger.failure('The provider rule set was not asked for', failure);
            return;
          case Success(:final value):
            device = value;
        }
      }
      final answer = await ref.read(subscriptionFetchProvider)(
        url,
        {'user-agent': ?source.userAgent},
        limit: _aloneLimit,
        hostHeaders: device,
      );
      final body = answer.body;
      if (body == null) {
        _logger.warning(
          'The provider rule set did not arrive: ${answer.failure?.name}',
        );
        return;
      }
      read = await parseProviderRuleSetApart(body);
    } else if (meta.happRouting case final String link) {
      read = await parseHappRoutingApart(link);
    } else {
      return;
    }
    await ref
        .read(providerRulesControllerProvider.notifier)
        .offer(groupId, read, automatic: automatic);
  }

  /// Every subscription whose interval has run out, one at a time. At
  /// [launch] also those fetched at every start.
  Future<void> refreshDue({DateTime? now, bool launch = false}) {
    final begun = now ?? DateTime.now();
    return _refreshWhere(
      (source, at) =>
          source.dueAt(at) ||
          (launch &&
              source.refreshesOnLaunch &&
              !source.pausedAt(at) &&
              !source.heldOffAt(at) &&
              !(source.arrival.updatedAt?.isAfter(begun) ?? false)),
      now: now,
    );
  }

  /// Each is asked about right before its turn: those before it take time, and
  /// a refresh by hand meanwhile may have put it off.
  Future<void> _refreshWhere(
    bool Function(SubscriptionSource source, DateTime at) wanted, {
    required DateTime? now,
  }) async {
    final snapshot = await ref.read(serversControllerProvider.future);
    for (final id in [for (final group in snapshot.catalog.groups) group.id]) {
      final stored = await ref.read(serversControllerProvider.future);
      final source = stored.catalog.groupWithId(id)?.subscription;
      if (source != null && wanted(source, now ?? DateTime.now())) {
        await refresh(id, automatic: true);
      }
    }
  }

  /// Those that failed: a provider blocked on this network may answer through
  /// the tunnel just raised.
  Future<void> retryFailed({DateTime? now}) => _refreshWhere(
    (source, at) => source.failure != null && !source.heldOffAt(at),
    now: now,
  );

  /// The provider's title at once, and at every update after. A group stored
  /// without a title is asked for it.
  Future<Result<void>> followTitle(String groupId) async {
    final servers = ref.read(serversControllerProvider.notifier);
    final group = (await ref.read(serversControllerProvider.future)).catalog
        .groupWithId(groupId);
    final title = group?.subscription?.arrival.title;
    final saved = await servers.updateGroup(
      groupId,
      (group) => group.copyWith(
        name: title,
        source: group.subscription?.copyWith(followsTitle: true),
      ),
    );
    if (saved is Failure || title != null) return saved;
    return refresh(groupId);
  }

  Future<Result<void>> setInterval(
    String groupId,
    SubscriptionInterval interval,
  ) => ref
      .read(serversControllerProvider.notifier)
      .updateGroup(
        groupId,
        (group) => group.copyWith(
          source: group.subscription?.copyWith(interval: interval),
        ),
      );

  /// Turned on, it is tried at once: a provider that refused without it is
  /// why it is turned on.
  Future<Result<void>> setSendsDeviceId(
    String groupId, {
    required bool sends,
  }) async {
    final saved = await ref
        .read(serversControllerProvider.notifier)
        .updateGroup(
          groupId,
          (group) => group.copyWith(
            source: group.subscription?.copyWith(sendsDeviceId: sends),
          ),
        );
    if (saved is Failure || !sends) return saved;
    return refresh(groupId);
  }

  /// Tried at once: the agent decides what the panel answers.
  Future<Result<void>> setUserAgent(String groupId, String? agent) async {
    final chosen = agent?.trim();
    final saved = await ref
        .read(serversControllerProvider.notifier)
        .updateGroup(
          groupId,
          (group) => group.copyWith(
            source: chosen == null || chosen.isEmpty
                ? group.subscription?.copyWith(clearUserAgent: true)
                : group.subscription?.copyWith(userAgent: chosen),
          ),
        );
    if (saved is Failure) return saved;
    return refresh(groupId);
  }

  /// How its screen shows the servers. The servers themselves do not change.
  Future<Result<void>> setView(String groupId, SubscriptionView view) => ref
      .read(serversControllerProvider.notifier)
      .updateGroup(
        groupId,
        (group) => group.copyWith(
          source: switch (group.source) {
            final SubscriptionSource source => source.copyWith(view: view),
            final PremiumSource source => source.copyWith(view: view),
            null => null,
          },
        ),
      );

  Future<Result<void>> setRefreshesOnLaunch(
    String groupId, {
    required bool refreshes,
  }) => ref
      .read(serversControllerProvider.notifier)
      .updateGroup(
        groupId,
        (group) => group.copyWith(
          source: group.subscription?.copyWith(launchChoice: refreshes),
        ),
      );

  Future<Result<void>> setServerResolvers(
    String groupId,
    List<String> resolvers,
  ) => ref
      .read(serversControllerProvider.notifier)
      .updateGroup(
        groupId,
        (group) => group.copyWith(
          source: group.subscription?.copyWith(serverResolvers: resolvers),
        ),
      );

  Future<Result<void>> setPick(String groupId, SubscriptionPick pick) => ref
      .read(serversControllerProvider.notifier)
      .updateGroup(
        groupId,
        (group) =>
            group.copyWith(source: group.subscription?.copyWith(pick: pick)),
      );

  /// Kept without a fetch: it is only asked once the address fails. Empty
  /// clears it, and the provider's, if any, applies again.
  Future<Result<void>> setFallbackAddress(
    String groupId,
    String address,
  ) async {
    final typed = address.trim();
    final url = httpsUrl(typed);
    if (typed.isNotEmpty && url == null) {
      return const Result.failure(
        SubscriptionFailure(SubscriptionFailureReason.notHttps),
      );
    }
    final group = (await ref.read(serversControllerProvider.future)).catalog
        .groupWithId(groupId);
    if (url != null && group?.subscription?.url == url.toString()) {
      return const Result.failure(
        SubscriptionFailure(SubscriptionFailureReason.sameAddress),
      );
    }
    return ref
        .read(serversControllerProvider.notifier)
        .updateGroup(
          groupId,
          (group) => group.copyWith(
            source: url == null
                ? group.subscription?.copyWith(clearFallbackUrl: true)
                : group.subscription?.copyWith(fallbackUrl: url.toString()),
          ),
        );
  }

  /// The new address is kept only once it answered. Its servers are matched
  /// to the old ones as any update matches them, so renames and the choice stay.
  Future<Result<void>> replaceAddress(String groupId, String address) async {
    final url = httpsUrl(address);
    if (url == null) {
      return const Result.failure(
        SubscriptionFailure(SubscriptionFailureReason.notHttps),
      );
    }
    final snapshot = await ref.read(serversControllerProvider.future);
    final group = snapshot.catalog.groupWithId(groupId);
    final source = group?.subscription;
    if (group == null || source == null) return const Result.success(null);
    if (source.url == url.toString()) return refresh(groupId);
    final taken = snapshot.catalog.groups.any(
      (other) =>
          other.id != groupId && other.subscription?.url == url.toString(),
    );
    if (taken) {
      return const Result.failure(
        SubscriptionFailure(SubscriptionFailureReason.duplicate),
      );
    }
    if (state.contains(groupId)) return const Result.success(null);
    state = {...state, groupId};
    try {
      return await _refresh(
        groupId,
        address: source.copyWith(url: url.toString(), clearFailure: true),
      );
    } finally {
      state = {...state}..remove(groupId);
    }
  }

  /// The fallback is asked only when the address is not there: a refusal or
  /// an answer with nothing in it is the provider's word, not a block. It is
  /// sent the address's own device id, [tag] only to the address it came from.
  Future<Result<_Answer>> _fetch(
    Uri url,
    SubscriptionSource source, {
    required SubscriptionEntityTag? tag,
  }) async {
    final Map<String, String> headers;
    switch (await _deviceHeaders(url, source)) {
      case Failure(:final failure):
        return Result.failure(failure);
      case Success(:final value):
        headers = {...value, 'user-agent': ?source.userAgent};
    }
    final fetch = ref.read(subscriptionFetchProvider);
    final fallback = httpsUrl(source.fallback ?? '');
    Map<String, String> tagged(Uri asked) => {
      ...headers,
      if (tag case (:final url, :final value) when url == asked.toString())
        'if-none-match': value,
    };

    final answer = await fetch(
      url,
      tagged(url),
      limit: fallback == null ? _aloneLimit : _beforeFallbackLimit,
    );
    final missing =
        answer.failure == HttpsFetchFailure.unreachable ||
        answer.failure == HttpsFetchFailure.unavailable;
    if (fallback == null || !missing) {
      return _read(
        answer,
        from: url,
        fromFallback: false,
        sentDeviceId: source.sendsDeviceId,
      );
    }
    return _read(
      await fetch(fallback, tagged(fallback), limit: _fallbackLimit),
      from: fallback,
      fromFallback: true,
      sentDeviceId: source.sendsDeviceId,
    );
  }

  /// Empty unless the subscription is allowed to send them.
  Future<Result<Map<String, String>>> _deviceHeaders(
    Uri url,
    SubscriptionSource source,
  ) async {
    if (!source.sendsDeviceId) return const Result.success({});
    return switch (await ref.read(deviceIdentityProvider.future)) {
      Failure(:final failure) => Result.failure(failure),
      Success(:final value) => Result.success(value.headersFor(url)),
    };
  }

  Future<Result<_Answer>> _read(
    HttpsAnswer answer, {
    required Uri from,
    required bool fromFallback,
    required bool sentDeviceId,
  }) async {
    final body = answer.body;
    final failure = answer.failure;
    if (failure == HttpsFetchFailure.unchanged) {
      return Result.success(
        _Unchanged(headers: answer.headers, fromFallback: fromFallback),
      );
    }
    if (failure != null || body == null) {
      return Result.failure(
        SubscriptionFailure(switch (failure) {
          HttpsFetchFailure.refused ||
          HttpsFetchFailure.unavailable => SubscriptionFailureReason.refused,
          HttpsFetchFailure.tooLarge => SubscriptionFailureReason.tooLarge,
          HttpsFetchFailure.unreachable ||
          HttpsFetchFailure.unchanged ||
          null => SubscriptionFailureReason.unreachable,
        }, askAfter: _askAfter(answer.headers)),
      );
    }
    final parsed = await parseSubscriptionApart(body, headers: answer.headers);
    if (parsed.servers.isEmpty) {
      return Result.failure(
        emptySubscription(parsed, sentDeviceId: sentDeviceId),
      );
    }
    final entityTag = answer.headers['etag'];
    return Result.success(
      _Fetched(
        parsed: parsed,
        fromFallback: fromFallback,
        entityTag: entityTag == null || entityTag.isEmpty
            ? null
            : (url: from.toString(), value: entityTag),
      ),
    );
  }

  /// Everything chosen here stays: only the provider's word is replaced.
  SubscriptionSource _arrived(
    SubscriptionSource source,
    _Fetched fetched,
    SubscriptionMerge merge, {
    required bool first,
  }) {
    final meta = fetched.parsed.meta;
    return source.copyWith(
      clearFailure: true,
      arrival: SubscriptionArrival(
        title: meta.title,
        providerHours: meta.updateHours,
        usage: meta.usage,
        supportUrl: meta.supportUrl,
        webPageUrl: meta.webPageUrl,
        announce: meta.announce,
        announceUrl: meta.announceUrl,
        refreshesOnLaunch: meta.refreshesOnLaunch,
        fallbackUrl: meta.fallbackUrl,
        updatedAt: DateTime.now(),
        fromFallback: fetched.fromFallback,
        changes: first ? null : merge.changes,
        nodes: merge.nodes,
        skipped: fetched.parsed.skipped,
        entityTag: fetched.entityTag,
      ),
    );
  }
}

sealed class _Answer {
  const _Answer({required this.fromFallback});

  final bool fromFallback;
}

final class _Fetched extends _Answer {
  const _Fetched({
    required this.parsed,
    required super.fromFallback,
    required this.entityTag,
  });

  final ParsedSubscription parsed;
  final SubscriptionEntityTag? entityTag;
}

/// A 304: the servers held stand.
final class _Unchanged extends _Answer {
  const _Unchanged({required this.headers, required super.fromFallback});

  final Map<String, String> headers;
}

/// Null where nothing ticks, so a widget test holds no timer.
@Riverpod(keepAlive: true)
Duration? subscriptionTick(Ref ref) => null;

/// Checks the intervals on a tick and retries a failed subscription once a
/// tunnel comes up, Premium groups as well. Runs only while the application runs.
@Riverpod(keepAlive: true)
class SubscriptionUpkeep extends _$SubscriptionUpkeep {
  Timer? _timer;

  @override
  void build() {
    ref.onDispose(() => _timer?.cancel());
  }

  /// Called once, from the composition root.
  void start() {
    final controller = ref.read(subscriptionsControllerProvider.notifier);
    final premium = ref.read(premiumControllerProvider.notifier);
    final every = ref.read(subscriptionTickProvider);
    _timer?.cancel();
    _timer = every == null
        ? null
        : Timer.periodic(every, (_) {
            unawaited(controller.refreshDue());
            unawaited(premium.refreshDue());
          });
    ref.listen(connectionStateControllerProvider, (before, now) {
      if (now == ConnectionStatus.connected &&
          before != ConnectionStatus.connected) {
        unawaited(controller.retryFailed());
        unawaited(premium.retryFailed());
      }
    });
    unawaited(controller.refreshDue(launch: true));
    unawaited(premium.refreshDue(launch: true));
  }
}
