/// The id is all a server record keeps about a patch. It is spelt out, not
/// [Enum.name], so renaming a constant does not forget applied patches.
enum ServerPatchId {
  ipv6('ipv6'),
  portForwarding('portForwarding'),
  portRange('portRange'),
  isolation('isolation'),
  bbr('bbr'),
  keyExpiry('keyExpiry'),
  accessLimits('accessLimits'),
  pingQuiet('pingQuiet'),
  outboundAddress('outboundAddress'),
  multihop('multihop'),
  connectionRate('connectionRate'),
  pqPsk('pqPsk'),
  probeResponder('probeResponder'),
  torOnion('torOnion'),
  managedRules('managedRules'),
  tunnelResponder('tunnelResponder'),
  warpExit('warpExit'),
  exitBan('exitBan'),
  antiscan('antiscan'),
  innerNetwork('innerNetwork'),
  journalCap('journalCap');

  const ServerPatchId(this.wireName);

  final String wireName;

  static ServerPatchId? fromWireName(String name) {
    for (final id in values) {
      if (id.wireName == name) return id;
    }
    return null;
  }
}

/// [unknown] means the server was not reached, the opposite of [absent].
enum ServerPatchState { applied, absent, unknown }

/// What an applied patch reports about the service it runs, read with the probe.
sealed class PatchLiveStatus {
  const PatchLiveStatus();
}

/// How far Tor got joining its network, [stuck] once it said it cannot go on.
final class TorBootstrap extends PatchLiveStatus {
  const TorBootstrap({required this.percent, this.stuck = false});

  final int percent;
  final bool stuck;

  bool get done => percent >= 100;

  @override
  bool operator ==(Object other) =>
      other is TorBootstrap && other.percent == percent && other.stuck == stuck;

  @override
  int get hashCode => Object.hash(percent, stuck);
}

/// What the WARP exit answered through itself. [region] is Cloudflare's.
/// [addresses] is how many a tunnel container's sets hold, null for XRay.
final class WarpTrace extends PatchLiveStatus {
  const WarpTrace({required this.answered, this.region, this.addresses});

  final bool answered;
  final String? region;
  final int? addresses;

  @override
  bool operator ==(Object other) =>
      other is WarpTrace &&
      other.answered == answered &&
      other.region == region &&
      other.addresses == addresses;

  @override
  int get hashCode => Object.hash(answered, region, addresses);
}
