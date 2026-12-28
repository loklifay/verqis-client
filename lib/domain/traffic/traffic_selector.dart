import 'package:meta/meta.dart';

import '../../core/ids.dart';
import '../server/subscription.dart';

/// Where a selector sends what it matches.
enum SelectorMode { manual, auto, direct, block }

/// How [SelectorMode.auto] picks among its servers.
enum SelectorAutoPick {
  /// The fastest by the app's own probes when the session starts, kept until it
  /// ends.
  session,

  /// The core's balancer, which moves to whichever answers fastest.
  dynamic,
}

/// How the sites and the applications of one selector combine.
enum SelectorMatch {
  /// A flow to one of its sites or from one of its applications.
  any,

  /// A flow from one of its applications to one of its sites.
  all,
}

/// The probe the core's balancer asks when nothing else is set: the one the
/// app's own probe of XRay servers asks first.
const String defaultSelectorProbeUrl = 'https://www.gstatic.com/generate_204';

/// A way out through a server other than the session's. Sites are rules and
/// categories pointing here by [id], applications are listed here.
@immutable
final class TrafficSelector {
  const TrafficSelector({
    required this.id,
    required this.name,
    this.enabled = true,
    this.mode = SelectorMode.auto,
    this.serverIds = const [],
    this.autoPick = SelectorAutoPick.session,
    this.probeUrl,
    this.match = SelectorMatch.any,
    this.appPackages = const [],
    this.appPaths = const [],
  });

  TrafficSelector.named(this.name)
    : id = newLocalId(),
      enabled = true,
      mode = SelectorMode.auto,
      serverIds = const [],
      autoPick = SelectorAutoPick.session,
      probeUrl = null,
      match = SelectorMatch.any,
      appPackages = const [],
      appPaths = const [];

  final String id;
  final String name;

  /// Off, its sites and applications go the way the rules without it say.
  final bool enabled;
  final SelectorMode mode;

  /// The servers [SelectorMode.auto] picks among and [SelectorMode.manual]
  /// offers, in the order they were added.
  final List<String> serverIds;
  final SelectorAutoPick autoPick;

  /// Null asks [defaultSelectorProbeUrl].
  final String? probeUrl;
  final SelectorMatch match;

  /// Android packages and Windows paths are kept apart, as the per-app split
  /// keeps them.
  final List<String> appPackages;
  final List<String> appPaths;

  /// On either platform, as a backup brings the other one's.
  bool get hasApps => appPackages.isNotEmpty || appPaths.isNotEmpty;

  String get effectiveProbeUrl => probeUrl ?? defaultSelectorProbeUrl;

  List<String> appsFor({required bool onDesktop}) =>
      onDesktop ? appPaths : appPackages;

  /// [clearProbeUrl] returns the probe to the default.
  TrafficSelector copyWith({
    String? name,
    bool? enabled,
    SelectorMode? mode,
    List<String>? serverIds,
    SelectorAutoPick? autoPick,
    String? probeUrl,
    bool clearProbeUrl = false,
    SelectorMatch? match,
    List<String>? appPackages,
    List<String>? appPaths,
  }) => TrafficSelector(
    id: id,
    name: name ?? this.name,
    enabled: enabled ?? this.enabled,
    mode: mode ?? this.mode,
    serverIds: serverIds ?? this.serverIds,
    autoPick: autoPick ?? this.autoPick,
    probeUrl: clearProbeUrl ? null : probeUrl ?? this.probeUrl,
    match: match ?? this.match,
    appPackages: appPackages ?? this.appPackages,
    appPaths: appPaths ?? this.appPaths,
  );

  @override
  bool operator ==(Object other) =>
      other is TrafficSelector &&
      other.id == id &&
      other.name == name &&
      other.enabled == enabled &&
      other.mode == mode &&
      _sameList(other.serverIds, serverIds) &&
      other.autoPick == autoPick &&
      other.probeUrl == probeUrl &&
      other.match == match &&
      _sameList(other.appPackages, appPackages) &&
      _sameList(other.appPaths, appPaths);

  @override
  int get hashCode => Object.hash(
    id,
    name,
    enabled,
    mode,
    Object.hashAll(serverIds),
    autoPick,
    probeUrl,
    match,
    Object.hashAll(appPackages),
    Object.hashAll(appPaths),
  );
}

bool _sameList(List<String> first, List<String> second) {
  if (first.length != second.length) return false;
  for (var index = 0; index < first.length; index++) {
    if (first[index] != second[index]) return false;
  }
  return true;
}

/// What a selector leads to in the session about to be built. Server ids are
/// resolved to outbounds by the config codec, which drops what is not XRay.
@immutable
sealed class SelectorPick {
  const SelectorPick();
}

final class SelectorPickServer extends SelectorPick {
  const SelectorPickServer(this.serverId);

  final String serverId;
}

final class SelectorPickBalance extends SelectorPick {
  const SelectorPickBalance(this.serverIds, {required this.probeUrl});

  final List<String> serverIds;
  final String probeUrl;
}

final class SelectorPickDirect extends SelectorPick {
  const SelectorPickDirect();
}

final class SelectorPickBlock extends SelectorPick {
  const SelectorPickBlock();
}

/// Null for a selector with no server to lead to: its rules enter the session's
/// tunnel. [chosen] is the pick on this device, ignored unless it is a member.
/// [answers] are the fresh probes of the entrances.
SelectorPick? selectorPick(
  TrafficSelector selector, {
  String? chosen,
  Map<String, Duration> answers = const {},
  bool Function(String serverId)? leadsTo,
}) {
  final members = selector.serverIds;
  return switch (selector.mode) {
    SelectorMode.direct => const SelectorPickDirect(),
    SelectorMode.block => const SelectorPickBlock(),
    _ when members.isEmpty => null,
    SelectorMode.manual => SelectorPickServer(
      members.contains(chosen) ? chosen! : members.first,
    ),
    SelectorMode.auto => switch (selector.autoPick) {
      SelectorAutoPick.dynamic => SelectorPickBalance(
        members,
        probeUrl: selector.effectiveProbeUrl,
      ),
      SelectorAutoPick.session => switch (leadsTo == null
          ? members
          : members.where(leadsTo).toList()) {
        [] => null,
        final fit => SelectorPickServer(
          fastestServer({for (final id in fit) id: ?answers[id]}) ?? fit.first,
        ),
      },
    },
  };
}
