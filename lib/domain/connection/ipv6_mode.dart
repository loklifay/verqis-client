/// With an IPv4-only server and `AllowedIPs` claiming `::/0`, the family enters
/// the tunnel with nowhere to leave: nothing leaks and nothing works.
enum Ipv6Mode {
  /// Claimed by the tunnel and dropped, so a dual-stack application falls back
  /// to IPv4 at once.
  block,

  /// Goes out the ordinary path, the provider sees where it goes.
  bypass,

  /// Only where the server handed out an IPv6 address.
  tunnel;

  /// Without an issued address [tunnel] is [block] in effect.
  Ipv6Mode effectiveFor({required bool addressIssued}) =>
      this == tunnel && !addressIssued ? block : this;
}
