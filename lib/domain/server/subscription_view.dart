import 'package:meta/meta.dart';

enum SubscriptionSort { provider, ping, name, country, region }

/// What of a provider's emoji a server's name keeps on screen. The stored name
/// is never changed.
enum NameEmoji { keep, flag, all }

/// How one subscription's screen shows its servers: chosen there and kept with
/// the subscription. Every filter off is the provider's list as it came.
@immutable
final class SubscriptionView {
  const SubscriptionView({
    this.sort = SubscriptionSort.provider,
    this.hideSilent = false,
    this.pingFrom,
    this.pingTo,
    this.protocols = const <String>{},
    this.countries = const <String>{},
    this.nameEmoji = NameEmoji.flag,
  });

  static const SubscriptionView standard = SubscriptionView();

  final SubscriptionSort sort;

  /// Hides what a measurement found silent or could not ask. A server not yet
  /// measured stays.
  final bool hideSilent;

  /// In milliseconds, an answer outside them is hidden. Null for no bound.
  final int? pingFrom;
  final int? pingTo;

  /// The short protocol names shown, empty shows every one.
  final Set<String> protocols;

  /// Country codes of the servers' flags shown, empty shows every one.
  final Set<String> countries;

  final NameEmoji nameEmoji;

  bool get hasPingRange => pingFrom != null || pingTo != null;

  /// Whether a server may be missing from the screen because of this view.
  bool get filters =>
      hideSilent ||
      hasPingRange ||
      protocols.isNotEmpty ||
      countries.isNotEmpty;

  SubscriptionView copyWith({
    SubscriptionSort? sort,
    bool? hideSilent,
    Set<String>? protocols,
    Set<String>? countries,
    NameEmoji? nameEmoji,
  }) => SubscriptionView(
    sort: sort ?? this.sort,
    hideSilent: hideSilent ?? this.hideSilent,
    pingFrom: pingFrom,
    pingTo: pingTo,
    protocols: protocols ?? this.protocols,
    countries: countries ?? this.countries,
    nameEmoji: nameEmoji ?? this.nameEmoji,
  );

  /// Null at either end leaves that side open.
  SubscriptionView withPingRange(int? from, int? to) => SubscriptionView(
    sort: sort,
    hideSilent: hideSilent,
    pingFrom: from,
    pingTo: to,
    protocols: protocols,
    countries: countries,
    nameEmoji: nameEmoji,
  );

  @override
  bool operator ==(Object other) =>
      other is SubscriptionView &&
      other.sort == sort &&
      other.hideSilent == hideSilent &&
      other.pingFrom == pingFrom &&
      other.pingTo == pingTo &&
      other.protocols.length == protocols.length &&
      other.protocols.containsAll(protocols) &&
      other.countries.length == countries.length &&
      other.countries.containsAll(countries) &&
      other.nameEmoji == nameEmoji;

  @override
  int get hashCode => Object.hash(
    sort,
    hideSilent,
    pingFrom,
    pingTo,
    Object.hashAllUnordered(protocols),
    Object.hashAllUnordered(countries),
    nameEmoji,
  );
}
