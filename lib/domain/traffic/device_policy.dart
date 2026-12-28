import 'package:meta/meta.dart';

import 'app_group.dart';
import 'local_network_route.dart';
import 'rule_group.dart';

/// What holds for the machine whichever server it connects to: leak
/// protection, blocked apps and the local networks it stands on.
@immutable
final class DevicePolicy {
  const DevicePolicy({
    this.blockedAppPackages = const [],
    this.blockedAppPaths = const [],
    this.blockedAppNetworks = const {},
    this.blockedAppPauses = const {},
    this.blockNewAppsSince,
    this.newlyBlockedApps = const [],
    this.blockedAppsNotify = false,
    this.appGroups = const [],
    this.appGroupOf = const {},
    this.extraLocalNetworks = const [],
    this.localNetworksInTunnel = const [],
    this.localNetworksConnectedOnly = false,
    this.localNetworkRoutes = const [],
    this.killSwitch = KillSwitchMode.off,
    this.pauseOpensNetwork,
    this.exhaustionOpensNetwork = true,
    this.allowedDnsServers = const [],
    this.invisibleOnLan = false,
    this.checksListUpdates = true,
  });

  /// No network at all while a session is up, whatever the application list,
  /// the strict mode or its switch say. Never in the application list.
  final List<String> blockedAppPackages;
  final List<String> blockedAppPaths;

  /// Of [blockedAppPackages], those kept off one kind of network only.
  final Map<String, AppBlockNetwork> blockedAppNetworks;

  /// A blocked package or path let through until the moment, in UTC. One past
  /// its moment is blocked again, whether or not it was pruned yet.
  final Map<String, DateTime> blockedAppPauses;

  /// Android only, in UTC: an app installed later is blocked too, by the
  /// engine at once and by [blockedAppPackages] once the list is next read.
  final DateTime? blockNewAppsSince;

  /// Of [blockedAppPackages], those the switch above put there and nobody
  /// has touched since.
  final List<String> newlyBlockedApps;

  /// Android only: the session says the first refusal of each blocked app
  /// with a notification that can let it through.
  final bool blockedAppsNotify;

  /// Shared by the blocked apps and the application list, so a group switched
  /// off is off for both.
  final List<AppGroup> appGroups;

  /// A chosen or blocked package or path to the id of its group, absent when
  /// ungrouped.
  final Map<String, String> appGroupOf;

  /// Named local by hand, beside the built-in private and link-local ranges.
  /// They act only while the local network bypass is on.
  final List<String> extraLocalNetworks;

  /// Parts of the local networks that go through the VPN all the same, such
  /// as an office subnet a home network's private range would take.
  final List<String> localNetworksInTunnel;

  /// The built-in private ranges reach past the tunnel only where a network
  /// the device stands on holds them. What is named by hand stays whole.
  final bool localNetworksConnectedOnly;

  /// Local networks reached through a router of their own. Part of the set on
  /// every platform, laid through that router only on the desktop.
  final List<LocalNetworkRoute> localNetworkRoutes;

  final KillSwitchMode killSwitch;

  /// What the strict kill switch does during a pause, null until asked at the
  /// first pause.
  final bool? pauseOpensNetwork;

  /// Whether an exhausted fallback chain lifts the strict mode until the next
  /// connection. Separate from the pause answer and never asked: running out
  /// happens with nobody looking.
  final bool exhaustionOpensNetwork;

  /// Reachable while the kill switch blocks everything else. Empty means DNS is
  /// not restricted.
  final List<String> allowedDnsServers;

  /// The local network cannot open a connection to the machine while a tunnel
  /// is up. Only the desktop service acts on it.
  final bool invisibleOnLan;

  /// A fetched list that turns a control route waits for an answer. One switch
  /// for every profile, as a list is written to all of them together.
  final bool checksListUpdates;
}
