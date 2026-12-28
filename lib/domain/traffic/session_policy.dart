import 'package:meta/meta.dart';

import 'dns_record.dart';
import 'dns_transport.dart';
import 'resolver_rule.dart';
import 'rule_group.dart';
import 'traffic_rule.dart';
import 'traffic_selector.dart';

/// What may differ from one server to another. Each part is taken whole, so a
/// part is never assembled from two sources.
@immutable
final class SessionPolicy {
  const SessionPolicy({
    this.rules = const SessionRules(),
    this.apps = const SessionApps(),
    this.dns = const SessionDns(),
  });

  final SessionRules rules;
  final SessionApps apps;
  final SessionDns dns;
}

@immutable
final class SessionRules {
  const SessionRules({
    this.rulesEnabled = false,
    this.defaultDirection = RuleDirection.tunnel,
    this.rules = const [],
    this.groups = const [],
    this.domainStrategy,
    this.stunInTunnel = true,
    this.stalledToTunnel = false,
    this.favorites = const [],
    this.controlRoutes = const {},
    this.selectors = const [],
  });

  final bool rulesEnabled;

  /// Where everything no rule matched goes.
  final RuleDirection defaultDirection;

  final List<TrafficRule> rules;

  final List<RuleGroup> groups;

  /// Null keeps the strategy an imported XRay document carries, a set value
  /// overrides it.
  final DomainStrategy? domainStrategy;

  /// Android's router alone: a STUN binding request a rule sent past the
  /// tunnel goes into it, so WebRTC on a tunnelled page does not show the
  /// device's own address. Acts under a tunnel default only.
  final bool stunInTunnel;

  /// Android's router alone: a site that keeps dying past the tunnel goes into
  /// it until the session ends, unless a rule written by hand names it.
  final bool stalledToTunnel;

  /// Names and addresses a draft of the rules is checked against. Chosen by
  /// hand, so they travel with the rules.
  final List<String> favorites;

  /// Of [favorites], those a list update may not turn and the way each is to
  /// go. Never [RuleDirection.bypassDpi], which is a way past the tunnel.
  final Map<String, RuleDirection> controlRoutes;

  final List<TrafficSelector> selectors;
}

@immutable
final class SessionApps {
  const SessionApps({
    this.appsEnabled = false,
    this.appsMode = AppsMode.allExceptListed,
    this.appPackages = const [],
    this.appPaths = const [],
    this.strictSplitTunnel = true,
  });

  final bool appsEnabled;
  final AppsMode appsMode;

  /// Android packages and Windows paths are kept apart, so a backup restored
  /// across platforms carries both.
  final List<String> appPackages;
  final List<String> appPaths;

  /// Android only: refuses a tunnel flow whose owning app the per-app split
  /// excludes, so it cannot reach the tunnel and the server's address by binding
  /// to the tunnel interface. Acts only while a per-app split is in force.
  final bool strictSplitTunnel;

  SessionApps withLists({List<String>? appPackages, List<String>? appPaths}) =>
      SessionApps(
        appsEnabled: appsEnabled,
        appsMode: appsMode,
        appPackages: appPackages ?? this.appPackages,
        appPaths: appPaths ?? this.appPaths,
        strictSplitTunnel: strictSplitTunnel,
      );

  /// Itself where neither list holds any of [apps].
  SessionApps without(Set<String> apps) =>
      appPackages.any(apps.contains) || appPaths.any(apps.contains)
      ? withLists(
          appPackages: [
            for (final app in appPackages)
              if (!apps.contains(app)) app,
          ],
          appPaths: [
            for (final app in appPaths)
              if (!apps.contains(app)) app,
          ],
        )
      : this;

  /// Those of [apps] that [before] listed, back where they stood.
  SessionApps withPutBack(Set<String> apps, {required SessionApps before}) =>
      withLists(
        appPackages: listedAgain(appPackages, before.appPackages, apps),
        appPaths: listedAgain(appPaths, before.appPaths, apps),
      );
}

/// [current] with those of [apps] that [before] held at their old places. One
/// listed again meanwhile keeps the place it has.
List<String> listedAgain(
  List<String> current,
  List<String> before,
  Set<String> apps,
) {
  final restored = [...current];
  for (final (index, app) in before.indexed) {
    if (apps.contains(app) && !current.contains(app)) {
      restored.insert(index.clamp(0, restored.length), app);
    }
  }
  return restored;
}

@immutable
final class SessionDns {
  const SessionDns({
    this.primaryDns,
    this.secondaryDns,
    this.useAmneziaDns = true,
    this.resolveBypassLocally = true,
    this.resolverRules = const [],
    this.records = const [],
    this.dnsTransport = DnsTransport.plain,
    this.systemDns = false,
    this.tunnelOnlyDns = false,
  });

  /// Used when the server has none of its own, null means the protocol's
  /// defaults.
  final String? primaryDns;
  final String? secondaryDns;

  /// Whether a server known to run AmneziaDNS is asked through it, over the
  /// resolver its key carries. The original's `Conf/useAmneziaDns`.
  final bool useAmneziaDns;

  /// Whether a bypassed name is resolved on the local network: asked through
  /// the tunnel, it returns the node nearest the server. Only the desktop
  /// service acts on it, for the WireGuard family.
  final bool resolveBypassLocally;

  final List<ResolverRule> resolverRules;

  /// Names the session answers itself, ahead of [resolverRules]. Only the
  /// resolvers of the WireGuard family act on them.
  final List<DnsRecord> records;

  /// Covers [primaryDns] and [secondaryDns] only, a server's own resolver is
  /// left alone. Plain by default, as inside the tunnel encryption hides nothing.
  final DnsTransport dnsTransport;

  /// Names go to the resolvers of the network under the tunnel instead of the
  /// tunnel's own. Only the desktop service acts on it, for the WireGuard
  /// family.
  final bool systemDns;

  /// No query leaves past the tunnel: the session's resolvers are routed into
  /// it, a bypassed name is asked there too, and nothing falls back to the
  /// open path when they are silent. Overrules [resolveBypassLocally].
  final bool tunnelOnlyDns;
}
