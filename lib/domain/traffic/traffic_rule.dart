import 'dart:io';
import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../../core/ip/subnet.dart';
import '../../core/text/punycode.dart';
import '../protocol/vpn_protocol.dart';
import '../server/port_forwarding.dart';
import 'rule_list.dart';

/// Addresses by number, everything else by its readable form rather than
/// punycode — `рф` sorts under «р», not under «x».
int compareRuleValues(TrafficRule first, TrafficRule second) {
  if (first.kind == RuleKind.ip && second.kind == RuleKind.ip) {
    return compareAddresses(first.value, second.value);
  }
  return first.displayValue.toLowerCase().compareTo(
    second.displayValue.toLowerCase(),
  );
}

int compareRules(TrafficRule first, TrafficRule second) {
  final byKind = first.kind.index.compareTo(second.kind.index);
  if (byKind != 0) return byKind;
  final byValue = compareRuleValues(first, second);
  if (byValue != 0) return byValue;
  return (first.flow?.toString() ?? '').compareTo(
    second.flow?.toString() ?? '',
  );
}

enum RuleKind {
  ip,
  domain,

  /// A name and everything under it — the `*.ru` of the interface.
  zone,

  /// A pattern over the name only, in the syntax every consumer shares.
  regex,

  /// A country or a set from `geoip.dat`.
  geoip,

  /// A category from `geosite.dat`.
  geosite,

  /// The names and zones of a list file, valued by the SHA-256 of its bytes.
  list;

  /// Read off a name rather than off an address, which is how an import tells
  /// a list of sites from a dump of addresses.
  bool get aboutAName => switch (this) {
    domain || zone || regex || geosite || list => true,
    ip || geoip => false,
  };

  /// A list comes only from a fetched source. The editor never offers one, and
  /// [parseRule] reads none out of text.
  bool get typedByHand => this != list;
}

enum RuleDirection {
  tunnel,
  bypass,

  /// Goes where [bypass] goes, with the first payload of each flow reshaped
  /// against DPI. Only the Android router applies it whole, the XRay core does
  /// part, and the desktop WireGuard carries it as a plain [bypass].
  bypassDpi,

  block;

  bool get leavesTunnel => this == bypass || this == bypassDpi;

  /// With the bypass switched off [bypassDpi] acts as [bypass]. Storage keeps
  /// it, so switching back on restores it.
  RuleDirection withoutTheBypass({required bool enabled}) =>
      !enabled && this == bypassDpi ? bypass : this;
}

enum RuleNetwork { tcp, udp }

/// The flows to a rule's destination it holds for. A rule without one holds
/// for every flow there.
@immutable
final class FlowCondition {
  const FlowCondition._(this.network, this.ports);

  /// Null when nothing narrows the rule.
  static FlowCondition? of({
    RuleNetwork? network,
    List<PortRange> ports = const [],
  }) => network == null && ports.isEmpty
      ? null
      : FlowCondition._(
          network,
          List<PortRange>.unmodifiable(
            <PortRange>[...ports]
              ..sort((one, other) => one.from.compareTo(other.from)),
          ),
        );

  /// Null for TCP and UDP alike.
  final RuleNetwork? network;

  /// Ascending, empty for any port.
  final List<PortRange> ports;

  /// `443,6881-6889`, the spelling XRay, the classifier and the service read.
  String get portsText => ports.join(',');

  /// QUIC as the editor offers it: the port, not the handshake, so the desktop
  /// service can hold a filter to it as well.
  bool get isQuic => network == RuleNetwork.udp && portsText == '443';

  /// Protocol names, the same in every language: `QUIC`, `UDP 443`,
  /// `TCP/UDP 6881-6889`.
  String get label {
    if (isQuic) return 'QUIC';
    final named = network?.name.toUpperCase() ?? 'TCP/UDP';
    return portsText.isEmpty ? named : '$named $portsText';
  }

  /// `udp/443`, the form equality and sorting compare.
  @override
  String toString() => '${network?.name ?? ''}/$portsText';

  @override
  bool operator ==(Object other) =>
      other is FlowCondition && other.toString() == toString();

  @override
  int get hashCode => toString().hashCode;
}

/// The ports of a rule: empty text is any port.
PortListParse parseRulePorts(String text) => text.trim().isEmpty
    ? const PortListParse.parsed(<PortRange>[])
    : parsePortList(text);

@immutable
final class TrafficRule {
  const TrafficRule({
    required this.kind,
    required this.value,
    required this.direction,
    this.enabled = true,
    this.groupId,
    this.table,
    this.flow,
    this.selectorId,
  });

  final RuleKind kind;

  /// Canonical form: a CIDR for [RuleKind.ip], punycode for a name, a lowercase
  /// code for a set. Comparison and storage use this and nothing else.
  final String value;

  final RuleDirection direction;
  final bool enabled;

  /// Not part of identity.
  final String? groupId;

  /// A provider's own table, by the digest of the copy held here, null reads
  /// the device's. Not part of identity.
  final String? table;

  /// Part of identity: `youtube.com` into the tunnel and its UDP 443 refused
  /// are two rules.
  final FlowCondition? flow;

  /// A [RuleDirection.tunnel] rule's way out through a selector instead of the
  /// session's server. Not part of identity.
  final String? selectorId;

  /// Storage keeps the ASCII form.
  String get displayValue => kind == RuleKind.domain || kind == RuleKind.zone
      ? toUnicodeDomain(value)
      : value;

  /// The longest match wins, and a name beats the zone with the same value.
  /// Patterns stay off this scale — `.*` is short and matches everything.
  int get nameSpecificity =>
      nameSpecificityOf(value, exact: kind == RuleKind.domain);

  /// [clearGroup] takes the rule out of its group, a null [groupId] keeps it,
  /// and [clearSelector] does the same for [selectorId].
  TrafficRule copyWith({
    RuleDirection? direction,
    bool? enabled,
    String? groupId,
    bool clearGroup = false,
    String? table,
    String? selectorId,
    bool clearSelector = false,
  }) => TrafficRule(
    kind: kind,
    value: value,
    direction: direction ?? this.direction,
    enabled: enabled ?? this.enabled,
    groupId: clearGroup ? null : groupId ?? this.groupId,
    table: table ?? this.table,
    flow: flow,
    selectorId: clearSelector ? null : selectorId ?? this.selectorId,
  );

  @override
  bool operator ==(Object other) =>
      other is TrafficRule &&
      other.kind == kind &&
      other.value == value &&
      other.flow == flow;

  @override
  int get hashCode => Object.hash(kind, value, flow);
}

/// Why a rule cannot act on the protocol in use. Null means it can.
enum RuleUnsupportedReason {
  /// Nothing on this host turns a name into a route for the WireGuard family.
  namesNotRoutable,

  /// The desktop service in place matches no categories of names.
  setsNotMatched,

  /// The network's resolvers answer, and nothing watches what they say.
  namesOnSystemDns,

  /// Routes carry no port, and only a refusal is a filter beside them.
  flowNotRoutable,

  /// The advanced rules are switched off on this device.
  flowSwitchedOff,

  /// The desktop service in place keeps no rule lists.
  listsNotKept,
}

/// The longest match wins, and a name beats the zone with the same value.
int nameSpecificityOf(String value, {required bool exact}) =>
    value.length * 2 + (exact ? 1 : 0);

/// [routesNames], [keepsRuleLists] and [matchesCategories] are capabilities, so
/// the other side can be asked about too. [flowConditions] is the switch of the advanced rules.
RuleUnsupportedReason? ruleUnsupportedReason(
  TrafficRule rule, {
  required VpnProtocol? protocol,
  required bool onDesktop,
  required bool routesNames,
  required bool flowConditions,
  bool systemDns = false,
  bool keepsRuleLists = true,
  bool matchesCategories = true,
}) {
  if (rule.flow != null && !flowConditions) {
    return RuleUnsupportedReason.flowSwitchedOff;
  }
  final byKind = kindUnsupportedReason(
    rule,
    protocol: protocol,
    routesNames: routesNames,
    systemDns: systemDns,
    keepsRuleLists: keepsRuleLists,
    matchesCategories: matchesCategories,
  );
  if (byKind != null) return byKind;
  return flowConditionActs(
        rule,
        protocol: protocol,
        onDesktop: onDesktop,
        routesNames: routesNames,
      )
      ? null
      : RuleUnsupportedReason.flowNotRoutable;
}

/// [ruleUnsupportedReason] by the kind alone, for the paths that lay routes and
/// never take a rule with a condition.
RuleUnsupportedReason? kindUnsupportedReason(
  TrafficRule rule, {
  required VpnProtocol? protocol,
  required bool routesNames,
  bool systemDns = false,
  bool keepsRuleLists = true,
  bool matchesCategories = true,
}) {
  final isXray = protocol == VpnProtocol.xray || protocol == VpnProtocol.ssXray;
  if (isXray) return null;

  return switch (rule.kind) {
    RuleKind.ip => null,
    RuleKind.domain || RuleKind.zone || RuleKind.regex =>
      !routesNames
          ? RuleUnsupportedReason.namesNotRoutable
          : systemDns
          ? RuleUnsupportedReason.namesOnSystemDns
          : null,
    RuleKind.geoip =>
      routesNames ? null : RuleUnsupportedReason.namesNotRoutable,
    RuleKind.geosite =>
      !routesNames
          ? RuleUnsupportedReason.namesNotRoutable
          : !matchesCategories
          ? RuleUnsupportedReason.setsNotMatched
          : systemDns
          ? RuleUnsupportedReason.namesOnSystemDns
          : null,
    RuleKind.list =>
      !routesNames
          ? RuleUnsupportedReason.namesNotRoutable
          : !keepsRuleLists
          ? RuleUnsupportedReason.listsNotKept
          : systemDns
          ? RuleUnsupportedReason.namesOnSystemDns
          : null,
  };
}

/// True for a rule without a condition. The XRay core and the Android
/// classifier see every flow, the desktop service only refuses by one.
bool flowConditionActs(
  TrafficRule rule, {
  required VpnProtocol? protocol,
  required bool onDesktop,
  required bool routesNames,
}) {
  if (rule.flow == null) return true;
  if (protocol == VpnProtocol.xray || protocol == VpnProtocol.ssXray) {
    return true;
  }
  if (classifierIsTheEngine(
    protocol: protocol,
    onDesktop: onDesktop,
    routesNames: routesNames,
  )) {
    return true;
  }
  return onDesktop &&
      routesNames &&
      rule.direction == RuleDirection.block &&
      (protocol == VpnProtocol.awg || protocol == VpnProtocol.wireGuard);
}

/// Always for the WireGuard family on Android, so the address half travels in
/// the policy document too: whatever the interface left out the classifier
/// would never see. [routesNames] tells Android from iOS.
bool classifierIsTheEngine({
  required VpnProtocol? protocol,
  required bool onDesktop,
  required bool routesNames,
}) =>
    !onDesktop &&
    routesNames &&
    (protocol == VpnProtocol.awg ||
        protocol == VpnProtocol.wireGuard ||
        protocol == VpnProtocol.local);

/// Whether names go to the network's resolvers for this session: only the
/// desktop service does it, for the WireGuard family, and a policy restored on
/// a phone keeps the switch without acting on it.
bool systemDnsActs(
  bool systemDns, {
  required bool onDesktop,
  required VpnProtocol? protocol,
}) =>
    systemDns &&
    onDesktop &&
    (protocol == VpnProtocol.awg || protocol == VpnProtocol.wireGuard);

/// Why a pattern cannot be a rule. Null means it can.
enum RegexProblem {
  tooLong,
  syntax,

  /// A construct not every consumer of a rule has.
  unsupported,
}

/// Patterns cannot be indexed, so every one is walked on every lookup.
const int regexRuleMaxLength = 200;

/// Escapes that mean the same in Dart and RE2. Any other is refused, since
/// `\A` compiles on both and is the text start to RE2 but the letter to Dart.
const String _sharedEscapes = r'.-\+*?()[]{}|^$/dDwWsSbB';

/// Accepts only the subset Dart and RE2 (XRay core, desktop service, Android
/// classifier) share, so a pattern matches the same everywhere it is sent.
RegexProblem? regexProblem(String pattern) {
  final trimmed = pattern.trim();
  if (trimmed.isEmpty) return RegexProblem.syntax;
  if (trimmed.length > regexRuleMaxLength) return RegexProblem.tooLong;
  if (_unsharedConstruct(trimmed)) return RegexProblem.unsupported;
  try {
    RegExp(trimmed, caseSensitive: false);
  } on FormatException {
    return RegexProblem.syntax;
  }
  return null;
}

/// Only what more typing cannot fix: an unshared construct or excess length.
/// An unfinished `[a-z` or `(?` is not reported until [regexProblem].
RegexProblem? regexProblemWhileTyping(String pattern) {
  final settled = _settledPart(pattern.trimRight());
  if (settled.trim().isEmpty) return null;
  final problem = regexProblem(settled);
  return problem == RegexProblem.syntax ? null : problem;
}

/// [pattern] without the construct at its end that is still being written.
String _settledPart(String pattern) {
  var settled = pattern;

  var backslashes = 0;
  for (var index = settled.length - 1; index >= 0; index--) {
    if (settled[index] != r'\') break;
    backslashes++;
  }
  if (backslashes.isOdd) settled = settled.substring(0, settled.length - 1);

  var openedAt = -1;
  for (var index = 0; index < settled.length; index++) {
    final char = settled[index];
    if (char == r'\') {
      index++;
    } else if (char == '[') {
      if (openedAt < 0) openedAt = index;
    } else if (char == ']') {
      openedAt = -1;
    }
  }
  if (openedAt >= 0) settled = settled.substring(0, openedAt);

  return settled.endsWith('(?')
      ? settled.substring(0, settled.length - 1)
      : settled;
}

bool _unsharedConstruct(String pattern) {
  var inClass = false;
  for (var index = 0; index < pattern.length; index++) {
    final char = pattern[index];
    if (char == '\\') {
      index++;
      if (index >= pattern.length) return true;
      if (!_sharedEscapes.contains(pattern[index])) return true;
      continue;
    }
    if (inClass) {
      // `[:alpha:]` is a POSIX class to RE2 and a set of letters to Dart.
      if (char == '[' &&
          index + 1 < pattern.length &&
          pattern[index + 1] == ':') {
        return true;
      }
      if (char == ']') inClass = false;
      continue;
    }
    if (char == '[') {
      inClass = true;
      continue;
    }
    // RE2 has no lookaround, and the port adds the inline flags itself.
    if (char == '(' &&
        index + 1 < pattern.length &&
        pattern[index + 1] == '?' &&
        !pattern.startsWith('(?:', index)) {
      return true;
    }
  }
  return inClass;
}

/// [name] arrives lowercased and in punycode. Patterns match
/// case-insensitively, as the Go consumers do with `(?i)`. A list answers
/// through [lists] and holds nothing it cannot read.
bool ruleMatchesName(TrafficRule rule, String name, {RuleListLookup? lists}) =>
    switch (rule.kind) {
      RuleKind.domain => rule.value == name,
      RuleKind.zone => rule.value == name || name.endsWith('.${rule.value}'),
      RuleKind.regex => _compiled(rule.value)?.hasMatch(name) ?? false,
      RuleKind.list => lists?.call(rule.value)?.specificityOf(name) != null,
      RuleKind.ip || RuleKind.geoip || RuleKind.geosite => false,
    };

final Map<String, RegExp?> _patterns = <String, RegExp?>{};

RegExp? _compiled(String pattern) => _patterns.putIfAbsent(pattern, () {
  try {
    return RegExp(pattern, caseSensitive: false);
  } on FormatException {
    return null;
  }
});

final RegExp _setCode = RegExp(r'^[a-z0-9][a-z0-9._@-]*$');
final RegExp _digest = RegExp(r'^[0-9a-f]{64}$');
final RegExp _scheme = RegExp(r'^[a-z][a-z0-9+.-]*://', caseSensitive: false);

/// Null when [value] is not a rule of [kind].
TrafficRule? parseRule({
  required RuleKind kind,
  required String value,
  required RuleDirection direction,
  String? groupId,
  FlowCondition? flow,
}) {
  if (!kind.typedByHand) return null;
  final normalized = normalizeRuleValue(kind, value);
  if (normalized == null) return null;
  return TrafficRule(
    kind: kind,
    value: normalized,
    direction: direction,
    groupId: groupId,
    flow: flow,
  );
}

/// A site typed or listed with no kind: the kind is read off the string and a
/// name without a dot is refused, as the original does. A bare name is a zone,
/// [exact] keeps it to the one name for formats such as `hosts`.
TrafficRule? siteRule({
  required String host,
  required RuleDirection direction,
  bool exact = false,
}) {
  final asAddress = normalizeCidr(host);
  if (asAddress != null) {
    return TrafficRule(
      kind: RuleKind.ip,
      value: asAddress,
      direction: direction,
    );
  }

  final rule = parseRule(
    kind: exact ? RuleKind.domain : RuleKind.zone,
    value: host,
    direction: direction,
  );
  if (rule == null || !rule.value.contains('.')) return null;
  return rule;
}

/// The canonical form of a value of [kind]: a CIDR for an address, punycode for
/// a name, a lowercase code for a set. Null when the text is not one of those.
String? normalizeRuleValue(RuleKind kind, String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return null;

  return switch (kind) {
    RuleKind.ip => normalizeCidr(trimmed),
    RuleKind.domain || RuleKind.zone => _nameOf(trimmed),
    // Lowercasing would turn `\W` into `\w`.
    RuleKind.regex => regexProblem(trimmed) == null ? trimmed : null,
    RuleKind.geoip || RuleKind.geosite =>
      _setCode.hasMatch(trimmed.toLowerCase()) ? trimmed.toLowerCase() : null,
    RuleKind.list => _digest.hasMatch(trimmed) ? trimmed : null,
  };
}

/// No top-level domain is all digits, so such a name is a broken address
/// (`203.0.113.0/33`, `300.1.1.1`) that would never match.
String? _nameOf(String value) {
  final name = toAsciiDomain(_hostOf(value));
  if (name == null || _digits.hasMatch(name.split('.').last)) return null;
  return name;
}

final RegExp _digits = RegExp(r'^[0-9]+$');

String _hostOf(String value) {
  var host = value.replaceFirst(_scheme, '');
  host = host.split('/').first;
  if (host.startsWith('*.')) host = host.substring(2);
  if (host.startsWith('.')) host = host.substring(1);
  if (host.endsWith('.')) host = host.substring(0, host.length - 1);
  return host;
}

/// Always an explicit prefix with the host bits cleared: Android's `addRoute`
/// throws on host bits that the desktop service masks silently.
String? normalizeCidr(String value) {
  final parts = value.trim().split('/');
  if (parts.length > 2) return null;

  final address = InternetAddress.tryParse(parts.first);
  if (address == null) return null;
  final full = address.type == InternetAddressType.IPv6 ? 128 : 32;

  if (parts.length == 1) return '${address.address}/$full';
  final prefix = int.tryParse(parts[1]);
  if (prefix == null || prefix < 0 || prefix > full) return null;
  return '${_masked(address, prefix).address}/$prefix';
}

InternetAddress _masked(InternetAddress address, int prefix) {
  final bytes = Uint8List.fromList(address.rawAddress);
  for (var index = 0; index < bytes.length; index++) {
    final bits = prefix - index * 8;
    if (bits >= 8) continue;
    bytes[index] &= bits <= 0 ? 0 : (0xFF << (8 - bits)) & 0xFF;
  }
  return InternetAddress.fromRawAddress(bytes, type: address.type);
}
