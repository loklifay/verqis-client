sealed class ProbeResult {
  const ProbeResult();
}

/// A handshake that decrypted under the config's keys, or an SSH banner through
/// the XRay entrance.
final class ProbeAnswered extends ProbeResult {
  const ProbeAnswered(this.roundTrip, {this.exchanges = 1});

  final Duration roundTrip;

  /// One for a handshake, three through XRay: connection, TLS and request.
  final int exchanges;

  Duration get perExchange => roundTrip ~/ exchanges;

  @override
  bool operator ==(Object other) =>
      other is ProbeAnswered &&
      other.roundTrip == roundTrip &&
      other.exchanges == exchanges;

  @override
  int get hashCode => Object.hash(roundTrip, exchanges);
}

/// Not «dead»: a filtered port or a dropped packet look the same, so a screen
/// must not show it as «offline».
final class ProbeSilence extends ProbeResult {
  const ProbeSilence([this.reason]);

  /// Why, as the XRay probe words it page by page: `name=timeout address=closed`.
  final String? reason;
}

/// A property of this device or config, not of the server.
final class ProbeUnaskable extends ProbeResult {
  const ProbeUnaskable(this.reason);

  final String reason;
}

/// The fastest answer, as a balancer settles on the fastest server, silence
/// before unaskable, which says nothing of the server.
ProbeResult bestProbeResult(Iterable<ProbeResult> results) {
  final answered = results.whereType<ProbeAnswered>();
  if (answered.isNotEmpty) {
    return answered.reduce(
      (best, next) => next.perExchange < best.perExchange ? next : best,
    );
  }
  return results.whereType<ProbeSilence>().firstOrNull ??
      results.firstOrNull ??
      const ProbeSilence();
}
