import 'package:meta/meta.dart';

import 'rule_group.dart';
import 'traffic_rule.dart';

enum RouteEngine {
  /// The Android router, for the WireGuard family and the serverless session.
  classifier,

  xray,

  /// The desktop service, for the WireGuard family.
  service,
}

enum RouteDirection {
  tunnel,
  bypass,
  bypassDpi,
  block,

  /// Answered on the device and never sent anywhere.
  local;

  bool get leavesTunnel => this == bypass || this == bypassDpi;
}

enum RouteReason {
  rule,
  byDefault,

  /// Where this session answers names.
  resolver,

  localNetwork,

  /// A rule from an imported XRay document rather than the policy.
  foreignRule,

  /// A route of the desktop service's split list, named by its prefix. The
  /// client that wrote the list maps it back to a rule.
  route,

  /// An address family the tunnel does not carry.
  family,

  /// The tunnel's own subnet, named by its prefix, which the LAN bypass
  /// leaves in the tunnel.
  tunnelSubnet,
}

/// What the engine does with a flow to one address, or to a name where no
/// address was known.
@immutable
final class RouteVerdict {
  const RouteVerdict({
    required this.direction,
    required this.reason,
    this.address,
    this.ruleKind,
    this.ruleValue,
    this.prefix,
    this.learned = false,
    this.moved = false,
    this.sharedAddress = false,
  });

  final String? address;
  final RouteDirection direction;
  final RouteReason reason;

  /// The XRay core knows only the kind of most rules, the value is then found
  /// in the policy.
  final RuleKind? ruleKind;
  final String? ruleValue;

  /// For [RouteReason.route] and [RouteReason.tunnelSubnet].
  final String? prefix;

  /// The name is on the session's learned bypass list.
  final bool learned;

  /// The site kept dying past the tunnel, so the session moved it inside.
  final bool moved;

  /// The rule is another name's: its answer laid the route of an address both
  /// names share.
  final bool sharedAddress;

  RouteVerdict withRuleValue(String value) => RouteVerdict(
    direction: direction,
    reason: reason,
    address: address,
    ruleKind: ruleKind,
    ruleValue: value,
    prefix: prefix,
    learned: learned,
    moved: moved,
    sharedAddress: sharedAddress,
  );

  @override
  bool operator ==(Object other) =>
      other is RouteVerdict &&
      other.address == address &&
      other.direction == direction &&
      other.reason == reason &&
      other.ruleKind == ruleKind &&
      other.ruleValue == ruleValue &&
      other.prefix == prefix &&
      other.learned == learned &&
      other.moved == moved &&
      other.sharedAddress == sharedAddress;

  @override
  int get hashCode => Object.hash(
    address,
    direction,
    reason,
    ruleKind,
    ruleValue,
    prefix,
    learned,
    moved,
    sharedAddress,
  );

  @override
  String toString() =>
      'RouteVerdict($address → ${direction.name} by ${reason.name}'
      '${ruleKind == null ? '' : ' ${ruleKind?.name}:$ruleValue'})';
}

/// Who is asked for the address of a name under this session.
enum ResolverRoute {
  /// The session's resolver, which asks through the tunnel first.
  session,

  named,

  /// The physical network's resolver, for names that leave past the tunnel.
  network,

  tunnel,

  /// Nobody, the profile's own record answers.
  record,

  /// Nobody, as the name is kept to the network's resolvers and the network
  /// has none for it.
  none,
}

@immutable
final class RouteExplanation {
  const RouteExplanation({
    required this.engine,
    required this.verdicts,
    this.resolver,
    this.resolverAddress,
    this.chosenInTunnel = false,
    this.app,
  });

  final RouteEngine engine;
  final List<RouteVerdict> verdicts;
  final ResolverRoute? resolver;
  final String? resolverAddress;

  /// An including list of programs is in force on the desktop: the routes
  /// answer for the other programs, the XRay core for what it sees.
  final bool chosenInTunnel;

  /// What the session does with the app the question named, null when none
  /// was named or the session cannot say.
  final AppRoute? app;
}

enum AppRouteVerdict {
  /// A proxy port takes whoever dials it.
  unjudged,
  blocked,

  /// Every flow of the app goes past the tunnel.
  bypass,

  /// Every flow of the app goes into the tunnel.
  tunnel,

  /// The route of the address is the app's route.
  rules,

  /// Only what the rules send into the tunnel reaches it, the rest goes past.
  rulesOnly,

  /// Only what the rules send into the tunnel reaches it, the rest of the
  /// tunnel is closed to the app.
  strict;

  /// Whether the route of the address still decides anything for the app.
  bool get addressMatters =>
      this != blocked && this != bypass && this != tunnel;
}

enum AppBlockReason {
  always,
  network,

  /// Installed after new apps were kept off the network, and not listed yet.
  newApp,
}

@immutable
final class AppRoute {
  const AppRoute(
    this.verdict, {
    this.reason,
    this.network,
    this.pausedUntil,
    this.folder,
    this.owner,
    this.leftOut = false,
    this.pending = false,
  });

  final AppRouteVerdict verdict;
  final AppBlockReason? reason;

  /// A block on one kind of network: why it holds, or why it does not now.
  final AppBlockNetwork? network;

  /// A block let through for a while, until then.
  final DateTime? pausedUntil;

  /// The chosen folder a program is listed through.
  final String? folder;

  /// The other package of the same Android uid the verdict comes from.
  final String? owner;

  /// Named by the settings, and missing from the list in force.
  final bool leftOut;

  /// Nothing holds the list now, so the verdict is read from the settings.
  final bool pending;
}
