import 'package:meta/meta.dart';

import '../../core/ids.dart';
import '../icons/chosen_icon.dart';
import 'rule_source.dart';

/// Which applications go through the tunnel. Android decides this in
/// `VpnService`, the desktop has no equivalent without a driver.
enum AppsMode { all, onlyListed, allExceptListed }

/// The XRay core's own names for how a connection is matched to a rule.
enum DomainStrategy {
  /// An address rule never matches a connection that came with a name.
  asIs,

  /// Resolves an unmatched name and retries against the address, at the cost
  /// of a lookup for every such connection.
  ipIfNonMatch,
}

/// The one kind of network a blocked app is kept off, Android only. An app
/// without one is kept off every network. Wi-Fi stands for Ethernet too.
enum AppBlockNetwork { cellular, wifi }

enum KillSwitchMode {
  off,

  /// Blocks while the tunnel is up but broken.
  soft,

  /// Blocks whenever the tunnel is not up, including before it starts.
  strict,
}

/// [enabled] is the group's own, so switching it back on restores each rule's
/// own state.
@immutable
final class RuleGroup {
  const RuleGroup({
    required this.id,
    required this.name,
    this.enabled = true,
    this.source,
    this.icon,
    this.selectorId,
  });

  RuleGroup.named(this.name, {this.enabled = true, this.source})
    : id = newLocalId(),
      icon = null,
      selectorId = null;

  final String id;
  final String name;
  final bool enabled;

  /// Null shows the mark every category without one shares.
  final ChosenIcon? icon;

  /// Null for a group filled by hand. A fetched group's rules are replaced on
  /// every fetch, so nothing may be filed under it by hand.
  final RuleSource? source;

  /// Sends the category's [RuleDirection.tunnel] rules through a selector,
  /// unless a rule names one of its own.
  final String? selectorId;

  bool get isFetched => source != null;

  RuleGroup copyWith({
    String? name,
    bool? enabled,
    RuleSource? source,
    bool clearSource = false,
    ChosenIcon? icon,
    String? selectorId,
    bool clearSelector = false,
  }) => RuleGroup(
    id: id,
    name: name ?? this.name,
    enabled: enabled ?? this.enabled,
    source: clearSource ? null : source ?? this.source,
    icon: icon ?? this.icon,
    selectorId: clearSelector ? null : selectorId ?? this.selectorId,
  );

  @override
  bool operator ==(Object other) => other is RuleGroup && other.id == id;

  @override
  int get hashCode => id.hashCode;
}
