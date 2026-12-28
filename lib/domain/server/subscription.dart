import 'package:meta/meta.dart';

import '../../core/collections.dart';
import '../../core/errors.dart';
import 'premium_account.dart';
import 'subscription_view.dart';

/// How often a subscription is fetched on its own. The provider's is its
/// `profile-update-interval`, a choice made here overrides it.
enum SubscriptionInterval {
  provider,
  manual,
  hours6,
  hours12,
  hours24;

  /// Null for [manual]. [providerHours] is the provider's last word, if any.
  Duration? every(int? providerHours) => switch (this) {
    provider => Duration(hours: providerHours ?? 12),
    manual => null,
    hours6 => const Duration(hours: 6),
    hours12 => const Duration(hours: 12),
    hours24 => const Duration(hours: 24),
  };
}

/// Which of a subscription's servers connecting raises.
enum SubscriptionPick {
  chosen,

  /// Measured on this network shortly before, or right then.
  fastest,
}

/// The fastest of [answered], by server id. [current] stays while it is within
/// a fifth or ten milliseconds of it, as a switch costs more than that.
String? fastestServer(Map<String, Duration> answered, {String? current}) {
  ({String id, Duration time})? best;
  for (final MapEntry(key: id, value: time) in answered.entries) {
    if (best == null || time < best.time) best = (id: id, time: time);
  }
  final held = current == null ? null : answered[current];
  if (best == null || held == null) return best?.id;
  final fifth = best.time ~/ 5;
  final slack = fifth > _pickSlack ? fifth : _pickSlack;
  return held <= best.time + slack ? current : best.id;
}

const Duration _pickSlack = Duration(milliseconds: 10);

/// Whose word a setting of a subscription is.
enum SettingOrigin {
  /// The provider said nothing and this application's own stands.
  application,
  provider,
  here,
}

/// What `subscription-userinfo` says. A field the provider left out is null.
@immutable
final class SubscriptionUsage {
  const SubscriptionUsage({
    this.upload,
    this.download,
    this.total,
    this.expire,
    this.refill,
  });

  final int? upload;
  final int? download;

  /// Null or zero means no cap.
  final int? total;

  final DateTime? expire;

  /// When the panel counts from zero again.
  final DateTime? refill;

  int get used => (upload ?? 0) + (download ?? 0);

  @override
  bool operator ==(Object other) =>
      other is SubscriptionUsage &&
      other.upload == upload &&
      other.download == download &&
      other.total == total &&
      other.expire == expire &&
      other.refill == refill;

  @override
  int get hashCode => Object.hash(upload, download, total, expire, refill);
}

/// What a server of the subscription was when it last arrived: how it is
/// found again, and the name the provider gave it.
@immutable
final class SubscriptionNode {
  const SubscriptionNode({required this.identity, required this.name});

  /// A digest of its connection parameters.
  final String identity;

  /// A name still equal to this was not renamed here and follows the provider.
  final String name;

  @override
  bool operator ==(Object other) =>
      other is SubscriptionNode &&
      other.identity == identity &&
      other.name == name;

  @override
  int get hashCode => Object.hash(identity, name);
}

/// What an update did to the servers. Only a server's connection counts as a
/// change, a rename by the provider does not.
@immutable
final class SubscriptionChanges {
  const SubscriptionChanges({
    this.added = 0,
    this.changed = 0,
    this.removed = 0,
    this.kept,
  });

  final int added;
  final int changed;

  /// [kept] among them.
  final int removed;

  /// Dropped by the provider, held for the live session on it.
  final String? kept;

  /// Removed and not held: what the update takes away.
  int get lost => kept == null ? removed : removed - 1;

  bool get isEmpty => added == 0 && changed == 0 && removed == 0;

  @override
  bool operator ==(Object other) =>
      other is SubscriptionChanges &&
      other.added == added &&
      other.changed == changed &&
      other.removed == removed &&
      other.kept == kept;

  @override
  int get hashCode => Object.hash(added, changed, removed, kept);
}

/// A line of the subscription no server came out of.
@immutable
final class SkippedNode {
  const SkippedNode({required this.name, required ConfigFailure this.failure})
    : savedReason = null;

  /// Read back as an earlier build saved it: one untranslated word.
  const SkippedNode.saved({
    required this.name,
    required String this.savedReason,
  }) : failure = null;

  final String name;
  final ConfigFailure? failure;
  final String? savedReason;

  @override
  bool operator ==(Object other) =>
      other is SkippedNode &&
      other.name == name &&
      other.failure == failure &&
      other.savedReason == savedReason;

  @override
  int get hashCode => Object.hash(name, failure, savedReason);
}

/// Who arranges a group's servers when it is not the user.
@immutable
sealed class GroupSource {
  const GroupSource();
}

/// The `ETag` of the answer the servers were read from, and the address that
/// gave it: the fallback answers with tags of its own.
typedef SubscriptionEntityTag = ({String url, String value});

/// What the provider said when the subscription last arrived. An update
/// replaces it whole, so nothing chosen here may live in it.
@immutable
final class SubscriptionArrival {
  const SubscriptionArrival({
    this.title,
    this.providerHours,
    this.usage,
    this.supportUrl,
    this.webPageUrl,
    this.announce,
    this.announceUrl,
    this.refreshesOnLaunch = false,
    this.fallbackUrl,
    this.updatedAt,
    this.fromFallback = false,
    this.changes,
    this.nodes = const {},
    this.skipped = const [],
    this.entityTag,
  });

  static const SubscriptionArrival none = SubscriptionArrival();

  /// `profile-title`, so a name given here can be taken back at once.
  final String? title;

  final int? providerHours;
  final SubscriptionUsage? usage;
  final String? supportUrl;
  final String? webPageUrl;
  final String? announce;
  final String? announceUrl;

  /// `update-always`, which a choice here overrides.
  final bool refreshesOnLaunch;

  /// Carries a token like the address itself.
  final String? fallbackUrl;

  /// Null until it first arrives. A failed fetch leaves it and the servers.
  final DateTime? updatedAt;

  /// The address did not answer and the fallback did.
  final bool fromFallback;

  /// Null for the first arrival, which had nothing to compare with.
  final SubscriptionChanges? changes;

  /// By server id.
  final Map<String, SubscriptionNode> nodes;

  final List<SkippedNode> skipped;

  final SubscriptionEntityTag? entityTag;

  /// A 304 to [entityTag]: the servers stand, and only the usage the answer
  /// names replaces the held one.
  SubscriptionArrival stoodAt(
    DateTime at, {
    required SubscriptionUsage? usage,
    required bool fromFallback,
  }) => SubscriptionArrival(
    title: title,
    providerHours: providerHours,
    usage: usage ?? this.usage,
    supportUrl: supportUrl,
    webPageUrl: webPageUrl,
    announce: announce,
    announceUrl: announceUrl,
    refreshesOnLaunch: refreshesOnLaunch,
    fallbackUrl: fallbackUrl,
    updatedAt: at,
    fromFallback: fromFallback,
    changes: const SubscriptionChanges(),
    nodes: nodes,
    skipped: skipped,
    entityTag: entityTag,
  );

  @override
  bool operator ==(Object other) =>
      other is SubscriptionArrival &&
      other.title == title &&
      other.providerHours == providerHours &&
      other.usage == usage &&
      other.supportUrl == supportUrl &&
      other.webPageUrl == webPageUrl &&
      other.announce == announce &&
      other.announceUrl == announceUrl &&
      other.refreshesOnLaunch == refreshesOnLaunch &&
      other.fallbackUrl == fallbackUrl &&
      other.updatedAt == updatedAt &&
      other.fromFallback == fromFallback &&
      other.changes == changes &&
      _sameNodes(other.nodes, nodes) &&
      listsEqual(other.skipped, skipped) &&
      other.entityTag == entityTag;

  @override
  int get hashCode => Object.hash(
    title,
    providerHours,
    usage,
    supportUrl,
    webPageUrl,
    announce,
    announceUrl,
    refreshesOnLaunch,
    fallbackUrl,
    updatedAt,
    fromFallback,
    changes,
    Object.hashAllUnordered(
      nodes.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    Object.hashAll(skipped),
    entityTag,
  );
}

/// Where a group's servers come from. The address carries the provider's
/// token, so it is a secret: kept encrypted, never logged.
@immutable
final class SubscriptionSource extends GroupSource {
  const SubscriptionSource({
    required this.url,
    this.interval = SubscriptionInterval.provider,
    this.followsTitle = true,
    this.sendsDeviceId = false,
    this.userAgent,
    this.launchChoice,
    this.fallbackUrl,
    this.serverResolvers = const [],
    this.pick = SubscriptionPick.chosen,
    this.view = SubscriptionView.standard,
    this.failure,
    this.failingSince,
    this.arrival = SubscriptionArrival.none,
  });

  /// How long updates may fail in a row before it is no longer fetched on its
  /// own.
  static const Duration givesUpAfter = Duration(days: 3);

  /// The longest a provider's `retry-after` holds the updates back.
  static const Duration longestHoldOff = Duration(days: 1);

  final String url;
  final SubscriptionInterval interval;

  /// The group takes the provider's title until it is renamed here.
  final bool followsTitle;

  /// Off unless allowed here: an id of this device the provider can count.
  final bool sendsDeviceId;

  /// Null for this application's own: a panel picks the format of its answer
  /// by the agent, and some answer only the ones they know.
  final String? userAgent;

  /// Fetched at every start of the application, whatever the interval says.
  /// Null takes the provider's word.
  final bool? launchChoice;

  /// Given here, stronger than the provider's.
  final String? fallbackUrl;

  /// Encrypted resolvers for its servers' names, as `tls://` or `https://`
  /// literals. The link that brought the subscription may name them.
  final List<String> serverResolvers;

  final SubscriptionPick pick;

  final SubscriptionView view;

  final SubscriptionFailure? failure;

  /// The first of the failures since the last success.
  final DateTime? failingSince;

  final SubscriptionArrival arrival;

  /// Null where none is known, or where it is the address itself.
  String? get fallback {
    final chosen = fallbackUrl ?? arrival.fallbackUrl;
    return chosen == url ? null : chosen;
  }

  /// Null when it is fetched only by hand.
  Duration? get every => interval.every(arrival.providerHours);

  SettingOrigin get titleOrigin => !followsTitle
      ? SettingOrigin.here
      : arrival.title == null
      ? SettingOrigin.application
      : SettingOrigin.provider;

  SettingOrigin get intervalOrigin => interval != SubscriptionInterval.provider
      ? SettingOrigin.here
      : arrival.providerHours == null
      ? SettingOrigin.application
      : SettingOrigin.provider;

  bool get refreshesOnLaunch => launchChoice ?? arrival.refreshesOnLaunch;

  SettingOrigin get launchOrigin => launchChoice != null
      ? SettingOrigin.here
      : arrival.refreshesOnLaunch
      ? SettingOrigin.provider
      : SettingOrigin.application;

  /// No provider names an agent: it is how the provider is asked.
  SettingOrigin get userAgentOrigin =>
      userAgent == null ? SettingOrigin.application : SettingOrigin.here;

  /// Failing for [givesUpAfter]: the button and a tunnel coming up still ask.
  bool pausedAt(DateTime now) => switch (failingSince) {
    final since? => now.difference(since) >= givesUpAfter,
    null => false,
  };

  /// The provider asked not to be asked before then. The button still asks.
  bool heldOffAt(DateTime now) => failure?.askAfter?.isAfter(now) ?? false;

  bool dueAt(DateTime now) {
    final step = every;
    final last = arrival.updatedAt;
    if (step == null || pausedAt(now) || heldOffAt(now)) return false;
    return last == null || now.difference(last) >= step;
  }

  /// A failure in a row keeps the time of the first.
  SubscriptionSource failedAt(SubscriptionFailure failure, DateTime at) =>
      copyWith(failure: failure, failingSince: failingSince ?? at);

  /// Null while it still works.
  InactiveSubscription? inactiveAt(DateTime now) {
    if (arrival.usage?.expire case final expire? when !expire.isAfter(now)) {
      return (reason: InactiveReason.expired, since: expire);
    }
    if (failingSince case final since? when pausedAt(now)) {
      return (reason: InactiveReason.failing, since: since);
    }
    return null;
  }

  SubscriptionSource copyWith({
    String? url,
    SubscriptionInterval? interval,
    bool? followsTitle,
    bool? sendsDeviceId,
    String? userAgent,
    bool clearUserAgent = false,
    bool? launchChoice,
    String? fallbackUrl,
    bool clearFallbackUrl = false,
    List<String>? serverResolvers,
    SubscriptionPick? pick,
    SubscriptionView? view,
    SubscriptionFailure? failure,
    DateTime? failingSince,
    bool clearFailure = false,
    SubscriptionArrival? arrival,
  }) => SubscriptionSource(
    url: url ?? this.url,
    interval: interval ?? this.interval,
    followsTitle: followsTitle ?? this.followsTitle,
    sendsDeviceId: sendsDeviceId ?? this.sendsDeviceId,
    userAgent: clearUserAgent ? null : userAgent ?? this.userAgent,
    launchChoice: launchChoice ?? this.launchChoice,
    fallbackUrl: clearFallbackUrl ? null : fallbackUrl ?? this.fallbackUrl,
    serverResolvers: serverResolvers ?? this.serverResolvers,
    pick: pick ?? this.pick,
    view: view ?? this.view,
    failure: clearFailure ? null : failure ?? this.failure,
    failingSince: clearFailure ? null : failingSince ?? this.failingSince,
    arrival: arrival ?? this.arrival,
  );

  @override
  bool operator ==(Object other) =>
      other is SubscriptionSource &&
      other.url == url &&
      other.interval == interval &&
      other.followsTitle == followsTitle &&
      other.sendsDeviceId == sendsDeviceId &&
      other.userAgent == userAgent &&
      other.launchChoice == launchChoice &&
      other.fallbackUrl == fallbackUrl &&
      listsEqual(other.serverResolvers, serverResolvers) &&
      other.pick == pick &&
      other.view == view &&
      other.failure == failure &&
      other.failingSince == failingSince &&
      other.arrival == arrival;

  @override
  int get hashCode => Object.hash(
    url,
    interval,
    followsTitle,
    sendsDeviceId,
    userAgent,
    launchChoice,
    fallbackUrl,
    Object.hashAll(serverResolvers),
    pick,
    view,
    failure,
    failingSince,
    arrival,
  );
}

enum InactiveReason {
  /// The provider's expiry has passed.
  expired,

  /// Updates have failed for [SubscriptionSource.givesUpAfter].
  failing,
}

typedef InactiveSubscription = ({InactiveReason reason, DateTime since});

bool _sameNodes(
  Map<String, SubscriptionNode> left,
  Map<String, SubscriptionNode> right,
) {
  if (left.length != right.length) return false;
  for (final MapEntry(:key, :value) in left.entries) {
    if (right[key] != value) return false;
  }
  return true;
}

/// By region: the gateway lists its countries in no order a person reads.
const SubscriptionView premiumView = SubscriptionView(
  sort: SubscriptionSort.region,
);

/// An Amnezia Premium subscription, read through the Amnezia gateway. This
/// installation is one device of it, and the group's only server is that
/// device's config. The key opens the whole subscription, so backups omit it.
@immutable
final class PremiumSource extends GroupSource {
  const PremiumSource({
    this.interval = SubscriptionInterval.hours12,
    this.refreshesOnLaunch = true,
    this.account,
    this.country,
    this.protocol = PremiumProtocol.awg,
    this.accessExpiresAt,
    this.issuedAt,
    this.updatedAt,
    this.failure,
    this.view = premiumView,
  });

  /// [SubscriptionInterval.provider] reads as twelve hours: the gateway names
  /// no interval of its own.
  final SubscriptionInterval interval;

  /// On by default: a read spends nothing, and an expiring access is what it
  /// finds.
  final bool refreshesOnLaunch;

  final PremiumAccount? account;

  /// The location this device's config was issued for, null before the first.
  final String? country;

  final PremiumProtocol protocol;

  /// When the access the gateway issued stops being accepted, apart from the
  /// subscription's own end.
  final DateTime? accessExpiresAt;

  /// When this app last got its config.
  final DateTime? issuedAt;

  final DateTime? updatedAt;
  final PremiumFailureReason? failure;
  final SubscriptionView view;

  bool dueAt(DateTime now) {
    final step = interval.every(null);
    final last = updatedAt;
    if (step == null) return false;
    return last == null || now.difference(last) >= step;
  }

  /// The gateway gives an issued access two hours, after which a new one is
  /// issued, but never under a live session, which a new issue would cut.
  bool accessExpiredAt(DateTime now) => switch ((country, accessExpiresAt)) {
    (_?, final expires?) => expires.isBefore(now),
    _ => false,
  };

  PremiumSource copyWith({
    SubscriptionInterval? interval,
    bool? refreshesOnLaunch,
    PremiumAccount? account,
    String? country,
    PremiumProtocol? protocol,
    DateTime? accessExpiresAt,
    DateTime? issuedAt,
    DateTime? updatedAt,
    PremiumFailureReason? failure,
    SubscriptionView? view,
    bool clearFailure = false,
    bool clearIssue = false,
  }) => PremiumSource(
    interval: interval ?? this.interval,
    refreshesOnLaunch: refreshesOnLaunch ?? this.refreshesOnLaunch,
    account: account ?? this.account,
    country: clearIssue ? null : country ?? this.country,
    protocol: protocol ?? this.protocol,
    accessExpiresAt: clearIssue
        ? null
        : accessExpiresAt ?? this.accessExpiresAt,
    issuedAt: clearIssue ? null : issuedAt ?? this.issuedAt,
    updatedAt: updatedAt ?? this.updatedAt,
    failure: clearFailure ? null : failure ?? this.failure,
    view: view ?? this.view,
  );

  @override
  bool operator ==(Object other) =>
      other is PremiumSource &&
      other.interval == interval &&
      other.refreshesOnLaunch == refreshesOnLaunch &&
      other.account == account &&
      other.country == country &&
      other.protocol == protocol &&
      other.accessExpiresAt == accessExpiresAt &&
      other.issuedAt == issuedAt &&
      other.updatedAt == updatedAt &&
      other.failure == failure &&
      other.view == view;

  @override
  int get hashCode => Object.hash(
    interval,
    refreshesOnLaunch,
    account,
    country,
    protocol,
    accessExpiresAt,
    issuedAt,
    updatedAt,
    failure,
    view,
  );
}
