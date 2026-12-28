import '../../core/errors.dart';
import '../../domain/server/subscription.dart';
import '../../domain/server/subscription_view.dart';
import 'json_read.dart';

const String _url = 'url';
const String _interval = 'interval';
const String _providerHours = 'providerHours';
const String _followsTitle = 'followsTitle';
const String _providerTitle = 'providerTitle';
const String _sendsDeviceId = 'sendsDeviceId';
const String _userAgent = 'userAgent';
const String _refreshesOnLaunch = 'refreshesOnLaunch';
const String _usage = 'usage';
const String _upload = 'upload';
const String _download = 'download';
const String _total = 'total';
const String _expire = 'expire';
const String _refill = 'refill';
const String _supportUrl = 'supportUrl';
const String _webPageUrl = 'webPageUrl';
const String _announce = 'announce';
const String _announceUrl = 'announceUrl';
const String _providerRefreshesOnLaunch = 'providerRefreshesOnLaunch';
const String _fallbackUrl = 'fallbackUrl';
const String _serverResolvers = 'serverResolvers';
const String _providerFallbackUrl = 'providerFallbackUrl';
const String _fromFallback = 'fromFallback';
const String _pick = 'pick';
const String _changes = 'changes';
const String _added = 'added';
const String _changed = 'changed';
const String _removed = 'removed';
const String _kept = 'kept';
const String _updatedAt = 'updatedAt';
const String _entityTag = 'entityTag';
const String _value = 'value';
const String _failure = 'failure';
const String _failureSaid = 'failureSaid';
const String _failingSince = 'failingSince';
const String _failureAskAfter = 'failureAskAfter';
const String _nodes = 'nodes';
const String _identity = 'identity';
const String _name = 'name';
const String _skipped = 'skipped';
const String _reason = 'reason';
const String _detail = 'detail';
const String _view = 'view';
const String _sort = 'sort';
const String _hideSilent = 'hideSilent';
const String _pingFrom = 'pingFrom';
const String _pingTo = 'pingTo';
const String _protocols = 'protocols';
const String _countries = 'countries';
const String _nameEmoji = 'nameEmoji';

Map<String, Object?> encodeSubscription(SubscriptionSource source) {
  final arrival = source.arrival;
  return {
    _url: source.url,
    _interval: source.interval.name,
    _providerHours: ?arrival.providerHours,
    if (!source.followsTitle) _followsTitle: false,
    _providerTitle: ?arrival.title,
    if (source.sendsDeviceId) _sendsDeviceId: true,
    _userAgent: ?source.userAgent,
    _refreshesOnLaunch: ?source.launchChoice,
    _fallbackUrl: ?source.fallbackUrl,
    if (source.serverResolvers.isNotEmpty)
      _serverResolvers: source.serverResolvers,
    if (source.pick != SubscriptionPick.chosen) _pick: source.pick.name,
    if (arrival.usage case final usage?)
      _usage: <String, Object?>{
        _upload: ?usage.upload,
        _download: ?usage.download,
        _total: ?usage.total,
        _expire: ?usage.expire?.toUtc().toIso8601String(),
        _refill: ?usage.refill?.toUtc().toIso8601String(),
      },
    _supportUrl: ?arrival.supportUrl,
    _webPageUrl: ?arrival.webPageUrl,
    _announce: ?arrival.announce,
    _announceUrl: ?arrival.announceUrl,
    if (arrival.refreshesOnLaunch) _providerRefreshesOnLaunch: true,
    _providerFallbackUrl: ?arrival.fallbackUrl,
    _updatedAt: ?arrival.updatedAt?.toUtc().toIso8601String(),
    if (arrival.fromFallback) _fromFallback: true,
    if (arrival.entityTag case (:final url, :final value))
      _entityTag: <String, Object?>{_url: url, _value: value},
    if (arrival.changes case final changes?)
      _changes: <String, Object?>{
        _added: changes.added,
        _changed: changes.changed,
        _removed: changes.removed,
        _kept: ?changes.kept,
      },
    _failure: ?source.failure?.reason.name,
    _failureSaid: ?source.failure?.said,
    _failingSince: ?source.failingSince?.toUtc().toIso8601String(),
    _failureAskAfter: ?source.failure?.askAfter?.toUtc().toIso8601String(),
    _nodes: {
      for (final MapEntry(:key, :value) in arrival.nodes.entries)
        key: <String, Object?>{_identity: value.identity, _name: value.name},
    },
    if (arrival.skipped.isNotEmpty)
      _skipped: [
        for (final node in arrival.skipped)
          <String, Object?>{
            _name: node.name,
            _reason: node.failure?.reason.name ?? node.savedReason,
            if (node.failure?.detail case final detail? when detail.isNotEmpty)
              _detail: detail,
          },
      ],
    if (source.view != SubscriptionView.standard)
      _view: encodeSubscriptionView(source.view),
  };
}

Map<String, Object?> encodeSubscriptionView(SubscriptionView view) => {
  _sort: view.sort.name,
  if (view.hideSilent) _hideSilent: true,
  _pingFrom: ?view.pingFrom,
  _pingTo: ?view.pingTo,
  if (view.protocols.isNotEmpty) _protocols: [...view.protocols],
  if (view.countries.isNotEmpty) _countries: [...view.countries],
  _nameEmoji: view.nameEmoji.name,
};

/// [absent] when nothing was stored: the view a source starts from.
SubscriptionView decodeSubscriptionView(
  Map<String, Object?> json, {
  SubscriptionView absent = SubscriptionView.standard,
}) => json.isEmpty
    ? absent
    : SubscriptionView(
        sort: _named(
          SubscriptionSort.values,
          readString(json, _sort),
          SubscriptionSort.provider,
        ),
        hideSilent: readBool(json, _hideSilent) ?? false,
        pingFrom: readInt(json, _pingFrom),
        pingTo: readInt(json, _pingTo),
        protocols: readStringList(json, _protocols).toSet(),
        countries: readStringList(json, _countries).toSet(),
        nameEmoji: _named(
          NameEmoji.values,
          readString(json, _nameEmoji),
          NameEmoji.flag,
        ),
      );

/// Null for no address: a group that is not a subscription.
SubscriptionSource? decodeSubscription(Map<String, Object?> json) {
  final url = readString(json, _url);
  if (url == null) return null;
  final usage = readObject(json, _usage);
  return SubscriptionSource(
    url: url,
    interval: _named(
      SubscriptionInterval.values,
      readString(json, _interval),
      SubscriptionInterval.provider,
    ),
    followsTitle: readBool(json, _followsTitle) ?? true,
    sendsDeviceId: readBool(json, _sendsDeviceId) ?? false,
    userAgent: readString(json, _userAgent),
    launchChoice: readBool(json, _refreshesOnLaunch),
    fallbackUrl: readString(json, _fallbackUrl),
    serverResolvers: readStringList(json, _serverResolvers),
    pick: _named(
      SubscriptionPick.values,
      readString(json, _pick),
      SubscriptionPick.chosen,
    ),
    view: decodeSubscriptionView(readObject(json, _view)),
    failure: switch (_maybeNamed(
      SubscriptionFailureReason.values,
      readString(json, _failure),
    )) {
      final reason? => SubscriptionFailure(
        reason,
        said: readString(json, _failureSaid),
        askAfter: _time(readString(json, _failureAskAfter)),
      ),
      null => null,
    },
    failingSince: _time(readString(json, _failingSince)),
    arrival: SubscriptionArrival(
      title: readString(json, _providerTitle),
      providerHours: readInt(json, _providerHours),
      usage: usage.isEmpty
          ? null
          : SubscriptionUsage(
              upload: readInt(usage, _upload),
              download: readInt(usage, _download),
              total: readInt(usage, _total),
              expire: _time(readString(usage, _expire)),
              refill: _time(readString(usage, _refill)),
            ),
      supportUrl: readString(json, _supportUrl),
      webPageUrl: readString(json, _webPageUrl),
      announce: readString(json, _announce),
      announceUrl: readString(json, _announceUrl),
      refreshesOnLaunch: readBool(json, _providerRefreshesOnLaunch) ?? false,
      fallbackUrl: readString(json, _providerFallbackUrl),
      updatedAt: _time(readString(json, _updatedAt)),
      fromFallback: readBool(json, _fromFallback) ?? false,
      entityTag: _entityTagOf(readObject(json, _entityTag)),
      changes: switch (readObject(json, _changes)) {
        final changes when changes.isEmpty => null,
        final changes => SubscriptionChanges(
          added: readInt(changes, _added) ?? 0,
          changed: readInt(changes, _changed) ?? 0,
          removed: readInt(changes, _removed) ?? 0,
          kept: readString(changes, _kept),
        ),
      },
      nodes: {
        for (final MapEntry(:key, :value) in readObject(json, _nodes).entries)
          if (value case final Map<String, Object?> node)
            if (readString(node, _identity) case final String identity)
              key: SubscriptionNode(
                identity: identity,
                name: readString(node, _name) ?? '',
              ),
      },
      skipped: [
        for (final node in readObjectList(json, _skipped)) _skippedNode(node),
      ],
    ),
  );
}

T _named<T extends Enum>(List<T> values, String? name, T fallback) =>
    _maybeNamed(values, name) ?? fallback;

/// Before the reason was a [ConfigFailureReason] it was a free word, shown
/// as is until the next fetch rewrites the list.
SkippedNode _skippedNode(Map<String, Object?> node) {
  final name = readString(node, _name) ?? '';
  final reason = readString(node, _reason) ?? '';
  return switch (_maybeNamed(ConfigFailureReason.values, reason)) {
    final known? => SkippedNode(
      name: name,
      failure: ConfigFailure(known, detail: readString(node, _detail) ?? ''),
    ),
    null => SkippedNode.saved(name: name, savedReason: reason),
  };
}

T? _maybeNamed<T extends Enum>(List<T> values, String? name) {
  for (final value in values) {
    if (value.name == name) return value;
  }
  return null;
}

DateTime? _time(String? value) =>
    value == null ? null : DateTime.tryParse(value)?.toLocal();

SubscriptionEntityTag? _entityTagOf(Map<String, Object?> json) =>
    switch ((readString(json, _url), readString(json, _value))) {
      (final String url, final String value) => (url: url, value: value),
      _ => null,
    };
